// Hosted Windows fixture recovery only, using the exact integrated header.
#include <QtCore>
#include "../stage33/voprenDomainWfp.h"
int main(int argc,char **argv) {
    QCoreApplication app(argc,argv);
    if(qEnvironmentVariable("GITHUB_ACTIONS")!="true"||qEnvironmentVariable("RUNNER_ENVIRONMENT")!="github-hosted"
        ||qEnvironmentVariable("RUNNER_OS")!="Windows"||qEnvironmentVariable("GITHUB_REPOSITORY")!="SergPoletaev/AmneziaVPN-Enhanced"
        ||argc!=2)return 2;
    if(app.arguments()[1]=="inspect"){
        const int state=VoprenDomainWfp::inspectFence();
        QTextStream(stdout)<<"STATE "<<state<<Qt::endl;
        return state<0?3:0;
    }
    if(app.arguments()[1]=="recover")return VoprenDomainWfp::recoverAbandoned()?0:4;
    return 2;
}
