#pragma once
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QElapsedTimer>
#include <QTimer>
#include <QUrlQuery>
#include <QVector>
#include <QVariantMap>
#include <algorithm>
#include <cmath>
#include <functional>
#include <utility>

namespace vopren {
inline double median(QVector<double> values) {
    if (values.isEmpty()) return -1;
    std::sort(values.begin(),values.end());
    const auto n=values.size();
    return n%2 ? values[n/2] : (values[n/2-1]+values[n/2])/2.0;
}
inline double successiveVariation(const QVector<double>& values) {
    if(values.size()<2) return -1;
    double sum=0;
    for(qsizetype i=1;i<values.size();++i) sum+=std::abs(values[i]-values[i-1]);
    return sum/(values.size()-1);
}

// Single sequential bounded run. The owner cancels all replies and deletes
// the manager; no detached workers, no writes, no redirect or credential retry.
class QualityProbe final : public QObject {
public:
    using Update=std::function<void(QVariantMap)>;
    QualityProbe(QNetworkAccessManager *manager,QUrl base,int downloadBytes,int uploadBytes,Update update,
                 int timeoutMs=12000)
        : QObject(manager),m_manager(manager),m_base(std::move(base)),m_down(downloadBytes),m_up(uploadBytes),
          m_update(std::move(update)),m_timeout(timeoutMs) {}
    void start(){ QTimer::singleShot(0,this,[this]{next();}); }
private:
    QNetworkAccessManager *m_manager;
    QUrl m_base;
    int m_down,m_up;
    Update m_update;
    int m_timeout;
    int m_step=0,m_errors=0;
    qint64 m_received=0,m_sent=0;
    bool m_oversize=false,m_timedOut=false,m_done=false;
    QElapsedTimer m_clock;
    QVector<double> m_samples;
    double m_download=-1,m_upload=-1;
    QString m_downStatus="pending",m_upStatus="pending";
    QString m_failure;
    int m_lastHttp=0;
    void publish(const QString &state) {
        m_update(QVariantMap{{"state",state},{"completed",m_step},{"total",8},
            {"latency_ms",median(m_samples)},{"variation_ms",successiveVariation(m_samples)},
            {"latency_samples",m_samples.size()},{"request_errors",m_errors},
            {"download_mbps",m_download},{"upload_mbps",m_upload},
            {"download_status",m_downStatus},{"upload_status",m_upStatus},
            {"last_http",m_lastHttp},{"failure",m_failure}});
    }
    void finish(const QString& state){ if(m_done)return; m_done=true; publish(state); }
    void next() {
        if(m_done)return;
        if(m_step>=8){finish(m_errors?"partial":"complete");return;}
        const int step=m_step;
        const bool upload=step==7, download=step==6;
        const int requested=upload?m_up:download?m_down:0;
        QUrl url=m_base;
        url.setPath(upload?"/__up":"/__down");
        QUrlQuery query;query.addQueryItem("bytes",QString::number(requested));url.setQuery(query);
        QNetworkRequest req(url);
        req.setAttribute(QNetworkRequest::RedirectPolicyAttribute,QNetworkRequest::ManualRedirectPolicy);
        req.setAttribute(QNetworkRequest::CookieLoadControlAttribute,QNetworkRequest::Manual);
        req.setAttribute(QNetworkRequest::CookieSaveControlAttribute,QNetworkRequest::Manual);
        req.setAttribute(QNetworkRequest::CacheLoadControlAttribute,QNetworkRequest::AlwaysNetwork);
        req.setAttribute(QNetworkRequest::CacheSaveControlAttribute,false);
        req.setTransferTimeout(m_timeout);
        req.setRawHeader("Accept-Encoding","identity");
        m_received=m_sent=0;m_oversize=m_timedOut=false;
        m_clock.start();
        QNetworkReply *reply=nullptr;
        if(upload){req.setHeader(QNetworkRequest::ContentTypeHeader,"application/octet-stream");
            reply=m_manager->post(req,QByteArray(m_up,'x'));
        }else reply=m_manager->get(req);
        reply->setReadBufferSize(65536);
        const qint64 cap=download?m_down:4096;
        auto drain=[this,reply,cap] {
            m_received+=reply->readAll().size();
            if(m_received>cap){m_oversize=true;reply->abort();}
        };
        connect(reply,&QNetworkReply::readyRead,this,drain);
        connect(reply,&QNetworkReply::uploadProgress,this,[this](qint64 sent,qint64){m_sent=std::max(m_sent,sent);});
        QTimer::singleShot(m_timeout,reply,[this,reply]{
            if(!reply->isFinished()){m_timedOut=true;reply->abort();}
        });
        connect(reply,&QNetworkReply::finished,this,[=] {
            m_received+=reply->readAll().size();
            const double ms=std::max<qint64>(1,m_clock.elapsed());
            const int http=reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            m_lastHttp=http;
            const auto error=reply->error();
            // Do not let queued signals from the previous reply alter the next sample.
            QObject::disconnect(reply,nullptr,this,nullptr);
            reply->deleteLater();
            if(error==QNetworkReply::OperationCanceledError && !m_timedOut && !m_oversize){
                finish("cancelled");return;
            }
            QString status="ok";
            if(m_oversize||m_received>cap)status="invalid_response";
            else if(m_timedOut||error==QNetworkReply::TimeoutError)status="timeout";
            else if(http==401||http==403||http==429)status="provider_restricted";
            else if(http>=300&&http<400)status="redirect_refused";
            else if(error!=QNetworkReply::NoError||http!=200)status="unavailable";
            else if((download&&m_received!=m_down)||(upload&&m_sent!=m_up)||(!upload&&!download&&m_received!=0))status="invalid_response";
            if(status!="ok"){++m_errors;m_failure=status;}
            if(download){m_downStatus=status;if(status=="ok")m_download=m_down*8.0/(ms*1000.0);}
            else if(upload){m_upStatus=status;if(status=="ok")m_upload=m_up*8.0/(ms*1000.0);}
            else if(step>0&&status=="ok")m_samples.append(ms);
            ++m_step;
            if(status=="provider_restricted"){finish("provider_restricted");return;}
            if(step==0&&status!="ok"){finish("unavailable");return;}
            if(m_step==8){finish(m_errors?"partial":"complete");return;}
            publish("running");
            QTimer::singleShot(0,this,[this]{next();});
        });
    }
};
}
