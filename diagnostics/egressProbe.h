#pragma once
#include <QHostAddress>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QTimer>
#include <QElapsedTimer>
#include <functional>
#include <memory>
namespace vopren {
inline QString parseEgress(const QByteArray &body, QAbstractSocket::NetworkLayerProtocol family)
{
    if (body.size() > 128) return {};
    const QHostAddress address(QString::fromLatin1(body.trimmed()));
    if (address.isNull() || address.isLoopback() || address.isMulticast() ||
        address.isLinkLocal() || address.isPrivateUse() ||
        address == QHostAddress::AnyIPv4 || address == QHostAddress::AnyIPv6 ||
        address.protocol() != family || !address.scopeId().isEmpty()) return {};
    return address.toString();
}
inline void queryEgress(QNetworkAccessManager *manager, const QUrl &url,
                        QAbstractSocket::NetworkLayerProtocol family,
                        std::function<void(QString, QString, int)> callback)
{
    QNetworkRequest request(url);
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
    request.setAttribute(QNetworkRequest::CookieLoadControlAttribute, QNetworkRequest::Manual);
    request.setAttribute(QNetworkRequest::CookieSaveControlAttribute, QNetworkRequest::Manual);
    request.setAttribute(QNetworkRequest::CacheLoadControlAttribute, QNetworkRequest::AlwaysNetwork);
    request.setAttribute(QNetworkRequest::CacheSaveControlAttribute, false);
    request.setTransferTimeout(10000);
    request.setRawHeader("Accept", "text/plain");
    auto *reply=manager->get(request);
    reply->setReadBufferSize(129);
    auto data=std::make_shared<QByteArray>();
    auto oversized=std::make_shared<bool>(false);
    auto timedOut=std::make_shared<bool>(false);
    auto timer=std::make_shared<QElapsedTimer>();
    timer->start();
    auto read=[reply,data,oversized] {
        *data += reply->read(129-data->size());
        if(data->size()>128) { *oversized=true; reply->abort(); }
    };
    QObject::connect(reply,&QNetworkReply::readyRead,reply,read);
    QTimer::singleShot(12000,reply,[reply,timedOut] {
        if(!reply->isFinished()){ *timedOut=true; reply->abort(); }
    });
    QObject::connect(reply,&QNetworkReply::finished,reply,[=] {
        if(!*oversized) *data += reply->read(129-data->size());
        const int http=reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        QString address,status;
        if(*oversized || data->size()>128) status="invalid_response";
        else if(*timedOut || reply->error()==QNetworkReply::TimeoutError) status="timeout";
        else if(http>=300 && http<400) status="redirect_refused";
        else if(reply->error()!=QNetworkReply::NoError || http!=200) status="unavailable";
        else { address=parseEgress(*data,family); status=address.isEmpty()?"invalid_response":"ok"; }
        callback(address,status,int(timer->elapsed()));
        reply->deleteLater();
    });
}
}
