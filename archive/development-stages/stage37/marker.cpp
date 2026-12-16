// Dedicated application identity for WFP test; only connects to loopback.
#include <winsock2.h>
#include <ws2tcpip.h>
#include <iostream>
#include <sstream>
#include <string>
#include <cstdlib>

int main(){
    WSADATA w{};
    if(WSAStartup(MAKEWORD(2,2),&w)!=0)return 2;
    SOCKET s=INVALID_SOCKET;bool tcp=true;
    auto closeSocket=[&](){if(s!=INVALID_SOCKET){closesocket(s);s=INVALID_SOCKET;}};
    auto error=[](const char *op){std::cout<<"ERROR "<<op<<" "<<WSAGetLastError()<<std::endl;};
    std::string line;
    while(std::getline(std::cin,line)){
        std::istringstream in(line);std::string op;in>>op;
        if(op=="quit")break;
        if(op=="close"){closeSocket();std::cout<<"OK"<<std::endl;continue;}
        if(op=="open"){
            int family=0,port=0;std::string proto;in>>family>>proto>>port;
            closeSocket();
            if((family!=4&&family!=6)||(proto!="tcp"&&proto!="udp")||port<1024||port>65535){std::cout<<"INVALID"<<std::endl;continue;}
            tcp=proto=="tcp";
            s=socket(family==4?AF_INET:AF_INET6,tcp?SOCK_STREAM:SOCK_DGRAM,tcp?IPPROTO_TCP:IPPROTO_UDP);
            if(s==INVALID_SOCKET){error("socket");continue;}
            DWORD timeout=1500;
            if(setsockopt(s,SOL_SOCKET,SO_RCVTIMEO,reinterpret_cast<const char*>(&timeout),sizeof(timeout))!=0
                ||setsockopt(s,SOL_SOCKET,SO_SNDTIMEO,reinterpret_cast<const char*>(&timeout),sizeof(timeout))!=0){error("timeout");closeSocket();continue;}
            sockaddr_storage storage{};int length=0;
            if(family==4){auto *a=reinterpret_cast<sockaddr_in*>(&storage);a->sin_family=AF_INET;a->sin_port=htons(static_cast<u_short>(port));a->sin_addr.s_addr=htonl(INADDR_LOOPBACK);length=sizeof(*a);}
            else{auto *a=reinterpret_cast<sockaddr_in6*>(&storage);a->sin6_family=AF_INET6;a->sin6_port=htons(static_cast<u_short>(port));a->sin6_addr=in6addr_loopback;length=sizeof(*a);}
            if(connect(s,reinterpret_cast<sockaddr*>(&storage),length)!=0){error("connect");closeSocket();continue;}
            std::cout<<"OK"<<std::endl;continue;
        }
        if(op=="ping"){
            std::string data;in>>data;
            if(s==INVALID_SOCKET||data.size()!=32){std::cout<<"INVALID"<<std::endl;continue;}
            int offset=0;
            while(offset<32){int n=send(s,data.data()+offset,32-offset,0);if(n==SOCKET_ERROR){error("send");break;}if(n<=0){std::cout<<"EOF"<<std::endl;break;}offset+=n;if(!tcp)break;}
            if(offset!=32)continue;
            std::string response(32,'\0');offset=0;
            while(offset<32){int n=recv(s,response.data()+offset,32-offset,0);if(n==SOCKET_ERROR){error("recv");break;}if(n==0){std::cout<<"EOF"<<std::endl;break;}offset+=n;if(!tcp)break;}
            if(offset==32)std::cout<<(response==data?"OK":"MISMATCH")<<std::endl;
            continue;
        }
        std::cout<<"INVALID"<<std::endl;
    }
    closeSocket();WSACleanup();return 0;
}
