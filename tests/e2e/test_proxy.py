"""PROXY protocol version 2 on port 19953.

A proxy in front of the server, such as HAProxy with `send-proxy-v2`, opens the
connection itself and puts a header with the address of the real client in
front of the query. The `proxy` service in tests/e2e/docker-compose.yml is
started with PROXY_PROTOCOL=yes and trusts the default networks, which hold the
test-runner; `proxy-untrusted` is built with PROXY_PROTOCOL=yes and trusts
192.0.2.0/24 only; `defaults` runs without the switch.

tests/run-e2e.sh reads the log of the `proxy` service after this file ran and
checks that the query log names the client address of the header.
"""
import socket
import struct

import dns.message
import pytest

from conftest import DEFAULTS, PROXY, PROXY_UNTRUSTED, address, records


PROXY_PORT = 19953
CLIENT = "203.0.113.7"
CLIENT_PORT = 40000
NAME = "proxy.example"
ADDRESS = "10.6.0.1"
UNTRUSTED_NAME = "untrusted.example"
# a server that rejects a query closes the connection, resets it or stays
# silent; an answer on the network of the stack takes milliseconds
TIMEOUT = 5

STREAM = 0x1
DATAGRAM = 0x2


def version_2(server, transport):
    """The binary header of PROXY protocol version 2, command PROXY, IPv4."""
    signature = b"\r\n\r\n\x00\r\nQUIT\n"
    block = (socket.inet_aton(CLIENT) + socket.inet_aton(address(server))
             + struct.pack("!HH", CLIENT_PORT, PROXY_PORT))
    return signature + bytes([0x21, 0x10 | transport]) + struct.pack("!H", len(block)) + block


def version_1(server):
    """The text header of PROXY protocol version 1."""
    return f"PROXY TCP4 {CLIENT} {address(server)} {CLIENT_PORT} {PROXY_PORT}\r\n".encode()


def _read(connection, size):
    data = b""
    while len(data) < size:
        chunk = connection.recv(size - len(data))
        if not chunk:
            return None
        data += chunk
    return data


def over_tcp(server, header, name=NAME):
    """The answer to a query sent after `header` to port 19953 over TCP, or None
    when the server rejects it; a port that is not open raises."""
    wire = dns.message.make_query(name, "A").to_wire()
    with socket.create_connection((address(server), PROXY_PORT), timeout=TIMEOUT) as connection:
        try:
            connection.sendall(header + struct.pack("!H", len(wire)) + wire)
            length = _read(connection, 2)
            data = length and _read(connection, struct.unpack("!H", length)[0])
        except (ConnectionResetError, BrokenPipeError, TimeoutError):
            return None
    return dns.message.from_wire(data) if data else None


def over_udp(server, header, name=NAME):
    """The answer to a datagram of `header` and a query to port 19953, or None
    when the server rejects it."""
    wire = dns.message.make_query(name, "A").to_wire()
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as connection:
        connection.settimeout(TIMEOUT)
        connection.sendto(header + wire, (address(server), PROXY_PORT))
        try:
            data, _ = connection.recvfrom(65535)
        except TimeoutError:
            return None
    return dns.message.from_wire(data)


def answered(answer):
    return [str(item) for section in answer.answer for item in section] if answer else None


# F23 -------------------------------------------------------------------------

def test_a_version_2_header_over_tcp_is_answered():
    assert answered(over_tcp(PROXY, version_2(PROXY, STREAM))) == [ADDRESS]


def test_a_version_2_header_over_udp_is_answered():
    assert answered(over_udp(PROXY, version_2(PROXY, DATAGRAM))) == [ADDRESS]


def test_a_version_1_header_is_rejected():
    # BIND reads version 2 only
    assert over_tcp(PROXY, version_1(PROXY)) is None


def test_a_query_without_a_header_is_rejected():
    assert over_tcp(PROXY, b"") is None
    assert over_udp(PROXY, b"") is None


def test_a_version_2_header_from_an_untrusted_source_is_rejected():
    assert over_tcp(PROXY_UNTRUSTED, version_2(PROXY_UNTRUSTED, STREAM), UNTRUSTED_NAME) is None
    assert over_udp(PROXY_UNTRUSTED, version_2(PROXY_UNTRUSTED, DATAGRAM), UNTRUSTED_NAME) is None


def test_port_9953_answers_without_a_header_beside_the_proxy_port():
    assert answered(over_tcp(PROXY, version_2(PROXY, STREAM))) == [ADDRESS]
    assert records(PROXY, NAME, "A") == [ADDRESS]
    assert records(PROXY, NAME, "A", tcp=True) == [ADDRESS]


def test_without_the_switch_port_19953_is_closed():
    # the control: the server with the switch accepts a connection on that port
    socket.create_connection((address(PROXY), PROXY_PORT), timeout=TIMEOUT).close()
    with pytest.raises(ConnectionRefusedError):
        socket.create_connection((address(DEFAULTS), PROXY_PORT), timeout=TIMEOUT)
