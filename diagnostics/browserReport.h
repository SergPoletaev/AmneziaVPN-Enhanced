#pragma once
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QUrl>
#include <QVariantMap>
#include <QStringList>
#include <QSet>
#include <QMap>
#include <QVector>
#include <algorithm>
#include <cmath>

namespace vopren {
inline QString benchmarkHost(QString s) {
    s=s.trimmed().toLower();
    if(s.endsWith('.'))s.chop(1);
    // Validate raw input before IDNA conversion; do not let normalization hide URL syntax.
    if(s.isEmpty()||s.size()>253||s.contains(QRegularExpression("[/:@?#%*\\\\\\s]")))return {};
    const auto ace=QString::fromLatin1(QUrl::toAce(s));
    static const QRegularExpression valid("^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?$");
    static const QRegularExpression local("\\.(localhost|local|lan|internal|home|test|invalid|onion|corp)$");
    if(!valid.match(ace).hasMatch()||local.match(ace).hasMatch())return {};
    return ace;
}
inline QStringList benchmarkHosts(const QString &text) {
    if(text.size()>30000)return {};
    QStringList out;
    for(const auto &value:text.split(QRegularExpression("\\s+"),Qt::SkipEmptyParts)){
        const auto host=benchmarkHost(value);
        if(host.isEmpty())return {};
        if(!out.contains(host))out.append(host);
        if(out.size()>100)return {};
    }
    return out;
}
inline QStringList defaultBenchmarkHosts(){
    return {"ya.ru","www.ozon.ru","www.avito.ru","www.gosuslugi.ru","www.sberbank.ru","vk.com",
        "www.wildberries.ru","mail.ru","rutube.ru","github.com","www.youtube.com","chatgpt.com"};
}
inline QStringList benchmarkPhases(){return {"baseline","full_tunnel","direct_exceptions","reconnected"};}
inline QVariantMap summarizeBrowserReport(QIODevice &input){
    struct Phase{int count=0,works=0,partial=0,blocked=0,failed=0,unrated=0;QSet<QString> sites;QVector<double> loads;};
    QMap<QString,Phase> phases;
    int lines=0,invalid=0,bytes=0;
    const auto names=benchmarkPhases();
    while(!input.atEnd()){
        // QIODevice may reserve a byte for its terminating NUL. Read beyond
        // the allowed limit and also reject a truncated physical line.
        auto line=input.readLine(262146);
        bytes+=line.size();
        if(bytes>4*1024*1024||line.size()>262144||(!line.endsWith('\n')&&!input.atEnd()))return {{"error","limit"}};
        if(line.isEmpty()&&!input.atEnd())return {{"error","read"}};
        if(lines==0&&line.startsWith("\xef\xbb\xbf"))line.remove(0,3);
        if(line.trimmed().isEmpty())continue;
        if(++lines>400)return {{"error","limit"}};
        QJsonParseError err;
        const auto doc=QJsonDocument::fromJson(line,&err);
        const auto o=doc.object();
        const auto phase=o.value("phase").toString(), site=benchmarkHost(o.value("site").toString());
        const auto verdict=o.value("verdict").toString();
        if(err.error!=QJsonParseError::NoError||!doc.isObject()||o.value("schema").toInt()!=1||
           o.value("kind").toString()!="browser_observation"||!names.contains(phase)||site.isEmpty()||
           !QStringList{"works","partial","blocked","failed","not_rated"}.contains(verdict)){
            ++invalid;continue;
        }
        auto &p=phases[phase];++p.count;p.sites.insert(site);
        if(verdict=="works")++p.works;
        else if(verdict=="partial")++p.partial;
        else if(verdict=="blocked")++p.blocked;
        else if(verdict=="failed")++p.failed;
        else ++p.unrated;
        const auto load=o.value("navigation").toObject().value("load_ms");
        if(load.isDouble()&&std::isfinite(load.toDouble())&&load.toDouble()>0&&load.toDouble()<=3600000)p.loads.append(load.toDouble());
    }
    if(!lines||lines==invalid)return {{"error","invalid_report"}};
    QVariantList rows;
    for(const auto &name:names){
        auto p=phases.value(name);std::sort(p.loads.begin(),p.loads.end());
        const auto n=p.loads.size();
        const double median=n?(n%2?p.loads[n/2]:(p.loads[n/2-1]+p.loads[n/2])/2):-1;
        rows.append(QVariantMap{{"phase",name},{"count",p.count},{"sites",p.sites.size()},{"works",p.works},{"partial",p.partial},
          {"blocked",p.blocked},{"failed",p.failed},{"unrated",p.unrated},{"median_ms",median},{"timed",n}});
    }
    return {{"rows",rows},{"accepted",lines-invalid},{"invalid",invalid}};
}
inline QVariantMap readBrowserReport(const QString &path){
    QFile f(path);
    if(!f.open(QIODevice::ReadOnly))return {{"error","open"}};
    if(f.size()>4*1024*1024)return {{"error","limit"}};
    return summarizeBrowserReport(f);
}
}
