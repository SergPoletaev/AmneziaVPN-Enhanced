"""Isolated DNS fixture worker. Real TUN target only on the hosted runner."""
import ipaddress
import json
import os
import socket
import struct
import sys
import threading
import time

POOL = ipaddress.ip_network('198.18.0.0/15')
DOMAINS = {'ya.ru', 'chatgpt.com', 'private.ru'}


def query_bytes(name):
    return (struct.pack('!6H', 0x4321, 0x0100, 1, 0, 0, 0)
            + b''.join(bytes([len(p)]) + p for p in name.encode('ascii').split(b'.'))
            + b'\x00\x00\x01\x00\x01')


def parse_reply(reply, query):
    if len(reply) < 12:
        raise ValueError('short DNS reply')
    ident, flags, qd, an, ns, ar = struct.unpack_from('!6H', reply)
    if ident != 0x4321 or flags & 0xFA0F != 0x8000 or (qd, an, ns, ar) != (1, 1, 0, 0):
        raise ValueError('DNS header mismatch')
    question = query[12:]
    pos = 12 + len(question)
    if reply[12:pos] != question:
        raise ValueError('DNS question mismatch')
    # Accept the usual compressed owner or the identical uncompressed name.
    if reply[pos:pos+2] == b'\xc0\x0c':
        pos += 2
    elif reply[pos:pos+len(question)-4] == question[:-4]:
        pos += len(question)-4
    else:
        raise ValueError('DNS owner mismatch')
    if len(reply) != pos+14:
        raise ValueError('DNS answer length mismatch')
    typ, cls, _, length = struct.unpack_from('!HHIH', reply, pos)
    address = ipaddress.ip_address(reply[pos+10:])
    if (typ, cls, length) != (1, 1, 4) or address not in POOL:
        raise ValueError('not a synthetic A answer')
    return str(address)


def exchange(name, tcp, target, limit=2.5):
    query = query_bytes(name)
    deadline = time.monotonic() + limit
    def budget(sock):
        left = deadline - time.monotonic()
        if left <= 0:
            raise TimeoutError('DNS deadline exceeded')
        sock.settimeout(left)
    def read_exact(sock, count):
        data = bytearray()
        while len(data) < count:
            budget(sock)
            part = sock.recv(count-len(data))
            if not part:
                raise EOFError('short TCP DNS frame')
            data.extend(part)
        return bytes(data)
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM if tcp else socket.SOCK_DGRAM) as sock:
        print('socket created; connect', file=sys.stderr, flush=True)
        budget(sock)
        sock.connect(target)
        print('connected; send', file=sys.stderr, flush=True)
        budget(sock)
        if tcp:
            sock.sendall(struct.pack('!H', len(query))+query)
            print('sent; receive TCP', file=sys.stderr, flush=True)
            size = struct.unpack('!H', read_exact(sock, 2))[0]
            if not 12 <= size <= 4096:
                raise ValueError('invalid TCP DNS frame size')
            reply = read_exact(sock, size)
        else:
            if sock.send(query) != len(query):
                raise OSError('short UDP send')
            print('sent; receive UDP', file=sys.stderr, flush=True)
            budget(sock)
            reply = sock.recv(4096)
        print('reply received', file=sys.stderr, flush=True)
    return parse_reply(reply, query)


def self_test():
    query = query_bytes('ya.ru')
    reply = (struct.pack('!6H', 0x4321, 0x8180, 1, 1, 0, 0) + query[12:]
             + b'\xc0\x0c' + struct.pack('!HHIH', 1, 1, 60, 4) + bytes([198, 18, 0, 7]))
    assert parse_reply(reply, query) == '198.18.0.7'
    for bad in (reply[:-1], b'\x00\x00'+reply[2:], reply[:-4]+bytes([1,2,3,4]),
                reply[:13]+b'x'+reply[14:], reply+b'\x00'):
        try:
            parse_reply(bad, query)
        except ValueError:
            pass
        else:
            raise AssertionError('invalid response accepted')
    for tcp in (False, True):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM if tcp else socket.SOCK_DGRAM) as server:
            server.bind(('127.0.0.1', 0))
            server.settimeout(2)
            if tcp:
                server.listen(1)
            errors = []
            def serve():
                try:
                    if tcp:
                        conn, _ = server.accept()
                        with conn, conn.makefile('rb') as stream:
                            conn.settimeout(2)
                            size = struct.unpack('!H', stream.read(2))[0]
                            assert stream.read(size) == query
                            frame = struct.pack('!H', len(reply)) + reply
                            conn.sendall(frame[:3])
                            conn.sendall(frame[3:])
                    else:
                        data, peer = server.recvfrom(4096)
                        assert data == query
                        server.sendto(reply, peer)
                except Exception as exc:
                    errors.append(exc)
            thread = threading.Thread(target=serve, daemon=True)
            thread.start()
            assert exchange('ya.ru', tcp, server.getsockname()) == '198.18.0.7'
            thread.join(3)
            assert not thread.is_alive() and not errors, errors
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as silent:
        silent.bind(('127.0.0.1', 0))
        start = time.monotonic()
        try:
            exchange('ya.ru', False, silent.getsockname(), .15)
        except TimeoutError:
            assert time.monotonic()-start < 2
        else:
            raise AssertionError('silent peer did not time out')
    print('DNS worker self-test PASS: UDP, fragmented TCP, malformed answers, silent peer')


def main():
    if sys.argv[1:] == ['--self-test']:
        self_test()
        return
    if (os.environ.get('GITHUB_ACTIONS') != 'true' or os.environ.get('RUNNER_ENVIRONMENT') != 'github-hosted'
            or os.environ.get('RUNNER_OS') != 'Windows' or os.environ.get('GITHUB_REPOSITORY') != 'SergPoletaev/AmneziaVPN-Enhanced'):
        raise SystemExit('Disposable hosted Windows runner only')
    if len(sys.argv) != 3 or sys.argv[1] not in DOMAINS or sys.argv[2] not in ('udp', 'tcp'):
        raise SystemExit('Unexpected fixture arguments')
    print(json.dumps({'address': exchange(sys.argv[1], sys.argv[2]=='tcp', ('169.254.254.2', 53))}), flush=True)


if __name__ == '__main__':
    main()
