# BIND DNS server

**Configure shared DNS defaults and individual domain records from environment variables.**

`mwaeckerlin/bind` serves authoritative DNS zones with a shared IP address, common subdomains and a default MX record. Individual domains can override these values and add their own records. Configuration is available at build time and at container startup.

The shell-free runtime contains BIND's `named`, `named-checkconf`, their dependencies and a compiled configuration program. BIND comes from Alpine packages. An earlier build was recorded at approximately 17MB; current sizes depend on the selected build and architecture.

## Operators

### Configuration

Configure the image through one of these methods:

1. At build time, define variables in `domains.sh`
2. At build time, define build arguments on command line or in `docker-compose.yaml`
3. At run time, set the same variables in the environment of the container
4. At run time, mount a volume containing your configuration to `/etc/bind`

Every variable below works in `domains.sh`, build arguments and the container environment. The build sources `domains.sh` after receiving the build arguments, so an unconditional assignment in that file overrides the corresponding argument; conditional assignments can preserve it. At startup, non-empty environment values override the built values individually. Empty or omitted values retain the build settings. For example, an image built with `DEFAULT_IP` and `DEFAULT_SUBDOMAINS` can take `DOMAINS` from the environment while keeping both defaults. An empty `RECURSION` cannot clear a recursion setting stored in the image.

When any configuration variable has a non-empty value at startup, the compiled init writes configuration into `/run/bind`, checks it with `named-checkconf` and starts `named` with that configuration. An invalid value stops the container with the variable name and cause. When all configuration variables are empty or absent, `named` uses `/etc/bind/named.conf`, including a configuration mounted there.

The serial number of the zones is the moment their configuration is written: the build, or the start when a non-empty configuration variable is given, unless `SERIAL` names one.

### Network access

DNS service runs on port 9953, over UDP and over TCP. The unprivileged port lets the container run beside a `named` of the host; TCP is what a client falls back to when an answer does not fit into one datagram, and it is the transport of a zone transfer.

With `PROXY_PROTOCOL=yes` the server also listens on port 19953, over UDP and TCP, for a proxy that passes the client address on; see [PROXY protocol](#proxy-protocol).

The compose file of this repository and the examples below publish the port on every address of the host, IPv4 and IPv6, as long as `BIND_ADDRESS` is unset or empty. `BIND_ADDRESS` limits it to one address of the host: `127.0.0.1` answers the local machine alone, an IPv6 address stands in brackets, such as `[::1]`. `0.0.0.0` publishes on every IPv4 address and on no IPv6 address.

### Variables

- `TTL`: time to live in seconds or as a bind time such as `1h30m` (default "3600")
- `SERIAL`: serial number, at most ten digits (default generated from date and time)
- `REFRESH`: refresh value in seconds (default "3600")
- `RETRY`: retry value in seconds (default "1800")
- `EXPIRE`: expiry value in seconds (default "604800")
- `NEGATIVE_CACHE_TTL`: negative cache time to live in seconds (default "1800")
- `TRANSFER`: IP address to allow DNS transfer (master to secondary), default "" — no transfer at all; see [Zone Transfer](#zone-transfer)
- `RECURSION`: who may have foreign names looked up here — an address, a network, a bind address list, or `any` (default "", the server answers for its own zones only); read [Recursion](#recursion) before you set it
- `RATE_LIMIT`: identical answers per second per client prefix (default "", no limit); recommended `10` on a public server, see [Rate Limit](#rate-limit)
- `SEVERITY`: how much the server logs to standard output, one of `critical`, `error`, `warning`, `notice`, `info`, `debug` (default "warning"); `info` logs a line per query, which is what you want while you hunt a problem and not in normal operation
- `MAILSERVER`: your mailserver for the `MX` record, set this variable, if all domains have the same mail server (default "@", means same name as domain)
- `NAMESERVER`: the name server in the `NS` record of every domain, a host name such as `ns1.example.com` (default "@", means same name as domain)
- `HOSTMASTER`: the mailbox of the person responsible for the zones in the `SOA` record, written with a dot instead of the `@`, so `hostmaster.example.com` stands for `hostmaster@example.com` (default "root._domain_" of each domain)
- `IPV6`: the IPv6 addresses the server listens on port 9953, a bind address list or `any` for all (default "none", the server listens on IPv4 only)
- `DEFAULT_IP`: the IPv4 address of the `A` record, required if default domains are given (default "")
- `DEFAULT_SUBDOMAINS`: subdomains to add to each default domain (default "\*")
- `DEFAULT_DOMAINS`: list of domains to be configured with `DEFAULT_SUBDOMAINS` and `DEFAULT_IP` (default "")
- `DOMAINS`: domain-specific configuration, with one `domain=address;subdomains;record;record` entry per line. An empty address or subdomain field uses `DEFAULT_IP` or `DEFAULT_SUBDOMAINS`. Subdomains are separated by spaces; `mail=A:123.45.67.89` gives one subdomain its own address. Further semicolon-separated fields become zone records, with `\t` representing a tab. For example, `domain.com=12.34.56.78;www mail` creates the domain and its `www` and `mail` subdomains.
- `PROXY_PROTOCOL`: `yes` opens port 19953 beside 9953, over UDP and TCP, where the server answers only a query that carries a PROXY protocol version 2 header from an address in `PROXY_TRUSTED_NETWORKS`; port 9953 stays as it is, without header (default "no"); read [PROXY protocol](#proxy-protocol) before you set it
- `PROXY_TRUSTED_NETWORKS`: the addresses the proxy connects from, IPv4 or IPv6 addresses or networks such as `10.0.1.0/24`, separated by commas (default "10.0.0.0/8,172.16.0.0/12,192.168.0.0/16")

### Examples

#### Shared defaults

This example assigns `12.34.56.78` to four domains and adds `www` and `mail` to each. These example values replace the image's empty domain list and wildcard subdomain default.

Set the variables in `domains.sh` or pass them as build arguments:

```sh
DEFAULT_IP='12.34.56.78'
DEFAULT_SUBDOMAINS='www mail'
DEFAULT_DOMAINS='domain1.com domain2.com domain3.com domain4.com'
```

The equivalent build command is:

```sh
docker build --rm --force-rm --build-arg DEFAULT_IP='12.34.56.78' --build-arg DEFAULT_SUBDOMAINS='www mail' --build-arg DEFAULT_DOMAINS='domain1.com domain2.com domain3.com domain4.com' --tag my-bind .
```

Run the image on the default port 9953, which can coexist with a host DNS server on port 53:

```sh
docker run -it --rm --name bind -p "${BIND_ADDRESS:+${BIND_ADDRESS:-}:}9953:9953/udp" my-bind
```

Query the generated records with `dig` or `nslookup`:

```sh
nslookup -port=9953 mail.domain3.com - localhost
dig @localhost -p 9953 www.domain4.com
```

The generated configuration file for `domain1.com` is in `/etc/bind/domain1.com` of the image and looks as follows:

```text
$TTL    3600
@       IN      SOA     domain1.com. root.domain1.com. (
                        1674151173      ; Serial
                        3600    ; Refresh
                        1800    ; Retry
                        604800  ; Expire
                        1800 )  ; Negative Cache TTL
;
@       IN      NS      @
@       IN      A       12.34.56.78
@       IN      MX 10   @
www     IN      CNAME   @
mail    IN      CNAME   @
```

#### Individual records

`DOMAINS` adds exceptions to the shared defaults. In this example, `domain5.com` keeps the default address for the domain and `www`, assigns `123.45.67.89` to `mail` and `test`, and adds a TXT record. Its `lists` subdomain has an A record for the default address and an MX record pointing to `domain5.com`.

A CNAME record cannot coexist with an MX record for the same name, so `lists=A:12.34.56.78` supplies an A record explicitly. `domain6.com` uses `123.45.67.89` with the default subdomains. Keep one domain per line and use `\t` for tabs in added records:

```sh
DOMAINS='
domain5.com=;www mail=A:123.45.67.89 test=A:123.45.67.89 lists=A:12.34.56.78;@\tIN\tTXT\t"v=spf1 a mx ip4:123.45.67.89 ~all";lists\tIN\tMX 10\tdomain5.com.
domain6.com=123.45.67.89
'
```

After setting `DOMAINS` as above, build with the shared defaults:

This command reads `DOMAINS` from the current shell. A definition in `domains.sh` is sourced separately during the build.

```sh
docker build --rm --force-rm --build-arg DEFAULT_IP='12.34.56.78' --build-arg DEFAULT_SUBDOMAINS='www mail' --build-arg DEFAULT_DOMAINS='domain1.com domain2.com domain3.com domain4.com' --build-arg "DOMAINS=${DOMAINS}" --tag my-bind .
```

The generated configuration for `domain5.com` in file `/etc/bind/domain5.com` of the image looks as follows:

```text
$TTL    3600
@       IN      SOA     domain5.com. root.domain5.com. (
                        1674169746      ; Serial
                        3600    ; Refresh
                        1800    ; Retry
                        604800  ; Expire
                        1800 )  ; Negative Cache TTL
;
@       IN      NS      @
@       IN      A       12.34.56.78
@       IN      MX 10   @
www     IN      CNAME   @
mail    IN      A       123.45.67.89
test    IN      A       123.45.67.89
lists   IN      A       12.34.56.78
@       IN      TXT     "v=spf1 a mx ip4:123.45.67.89 ~all"
lists   IN      MX 10   domain5.com.
```

#### Compose build

The same example added to `docker-compose.yaml`:

```yaml
services:
  bind:
    build:
      context: .
      args:
        DEFAULT_IP: 12.34.56.78
        DEFAULT_SUBDOMAINS: www mail
        DEFAULT_DOMAINS: domain1.com domain2.com domain3.com domain4.com
        DOMAINS: |-
          domain5.com=;www mail=A:123.45.67.89 test=A:123.45.67.89 lists=A:12.34.56.78;@\tIN\tTXT\t"v=spf1 a mx ip4:123.45.67.89 ~all";lists\tIN\tMX 10\tdomain5.com.
          domain6.com=123.45.67.89
    image: mwaeckerlin/bind
    ports:
      - "${BIND_ADDRESS:+${BIND_ADDRESS:-}:}9953:9953/udp"
```

#### Startup configuration

The published image is configured without a build of your own, with the same variables in the environment:

```sh
docker run -d --name bind -p "${BIND_ADDRESS:+${BIND_ADDRESS:-}:}9953:9953/udp" -p "${BIND_ADDRESS:+${BIND_ADDRESS:-}:}9953:9953/tcp" -e DEFAULT_IP='12.34.56.78' -e DEFAULT_SUBDOMAINS='www mail' -e DEFAULT_DOMAINS='domain1.com domain2.com domain3.com domain4.com' mwaeckerlin/bind
```

The same in `docker-compose.yaml`:

```yaml
services:
  bind:
    image: mwaeckerlin/bind
    environment:
      DEFAULT_IP: 12.34.56.78
      DEFAULT_SUBDOMAINS: www mail
      DEFAULT_DOMAINS: domain1.com domain2.com domain3.com domain4.com
      DOMAINS: |-
        domain5.com=;www mail=A:123.45.67.89 test=A:123.45.67.89 lists=A:12.34.56.78;@\tIN\tTXT\t"v=spf1 a mx ip4:123.45.67.89 ~all";lists\tIN\tMX 10\tdomain5.com.
        domain6.com=123.45.67.89
    ports:
      - "${BIND_ADDRESS:+${BIND_ADDRESS:-}:}9953:9953/udp"
      - "${BIND_ADDRESS:+${BIND_ADDRESS:-}:}9953:9953/tcp"
```

The log of the container names every domain with its address, and the generated configuration lies in `/run/bind` of the container.

### Security

The generated configuration is hardened for an authoritative-only server:

- **Authoritative queries.** `recursion no` limits the default server to its own zones. Response rate limiting also matters for authoritative answers, which can be reflected to a forged sender address.
- **No zone transfers by default:** `allow-transfer { none; }` globally; a transfer is only allowed for the zones and the address given in `TRANSFER`. Trade-off: if you operate a secondary DNS server, you must set `TRANSFER`, otherwise it will not receive the zones.
- **No version disclosure:** `version none` — queries for `version.bind` are refused.
- **No control channel:** `controls { }` and the generated `rndc.key` is removed, so no secret key ends up in the image layers; the server is controlled through container signals only.
- **Validated input:** domain names from `DOMAINS`/`DEFAULT_DOMAINS` are validated before they are rendered into file names and the bind configuration, at build time and at start. The values that end up in `named.conf` or in the fixed lines of a zone are checked as well: times and the serial are numbers, `SEVERITY` is a bind log level, `MAILSERVER`, `NAMESERVER` and `HOSTMASTER` are host names, `DEFAULT_IP` is an IPv4 address, and `TRANSFER`, `RECURSION` and `IPV6` are address lists without braces, quotes or line breaks, `PROXY_PROTOCOL` is `yes` or `no`, and every entry of `PROXY_TRUSTED_NETWORKS` is an IPv4 or IPv6 address with an optional prefix length, so no value can add a directive of its own. The free form records of `DOMAINS` are written into the zone as they stand, which is what they are for; `named-checkconf` checks the result before the server starts.
- **Minimal non-root image:** the final image contains only `named` and its libraries (no shell, no interpreter, no package manager), built `FROM mwaeckerlin/scratch`, which runs as an unprivileged user.

Since the image is built from the rolling latest Alpine bind package, rebuild and redeploy regularly to pick up bind security fixes.

#### Recursion

An authoritative server answers for its own zones. A recursive resolver also looks up other names by querying the DNS hierarchy. Operating a resolver gives its operator control over DNS resolution, including which provider filters apply. Recursion is off by default in this image.

`RECURSION` names who may use it: an address, a network, a bind address list, or `any` for everybody. What it costs you:

- **Reflection and amplification.** An attacker sends a small query with a **forged sender address**, the one of his victim. Your server sends the much larger answer to that victim. Your machine and your line carry the traffic, and your address is what the victim sees. This is what `RATE_LIMIT` below is for; it limits the damage and cannot remove it, because the server must still answer legitimate queries. Setting `RECURSION` without `RATE_LIMIT` is the combination that gets a server abused.
- **Cache poisoning.** A resolver keeps a cache. An attacker who manages to have a forged answer accepted poisons that cache for everyone using the server. Current bind makes this hard (random source ports, random query identifiers, DNSSEC validation where the zone is signed), so it is an attack that needs luck and volume rather than a trick — but the class exists only once recursion is on. Without recursion there is no cache and nothing to poison.
- **Your resources.** Every foreign lookup is work and traffic you pay for.

The narrow setting is a network, not `any`: `RECURSION='10.0.0.0/8; 192.168.0.0/16'` serves your own clients and nobody else. `any` on a public address makes an open resolver; do that only deliberately, with `RATE_LIMIT` set.

#### Rate Limit

`RATE_LIMIT` is the number of identical answers one client prefix gets per second (bind's response rate limiting). Above it, bind drops the answer or sends it truncated, which asks a genuine client to come back over TCP — where the sender address cannot be forged. It limits what your server contributes to an attack on somebody else, and it applies to an authoritative server too: reflection works with the zones you serve, recursion only makes the answers bigger.

Recommendation: `RATE_LIMIT='10'` for a public authoritative server; identical answers ten times per second per client prefix is far above what a real client asks for and far below what an attack needs. Set it lower only after watching the log. Unset there is no limit, which is the behaviour of every earlier version.

#### Zone Transfer

A zone transfer (`AXFR`) copies a complete zone from a primary server to a secondary. Ordinary queries request individual names; a transfer reveals every record in that zone, including administration, monitoring and test host names. Restrict transfers to the secondary servers that need them.

`TRANSFER` names the address of your secondary. Only that address may pull the zones, and it is notified when they change; everybody else is refused. Without the variable no transfer is allowed at all, which is right when every server of yours is built from the same image and none of them pulls.

The generated configuration authorises transfers by address. The image provides no built-in runtime setting for `TSIG` keys. An operator can supply TSIG configuration and keys through a mounted `/etc/bind`, provided all startup configuration variables are empty or absent so that the mounted configuration is used. Protect key files and use authenticated transfers or a protected channel when the network is outside your control.

#### PROXY protocol

A proxy in front of the server, such as HAProxy in a Docker Swarm, opens the connection to `named` itself, so `named` sees the address of the proxy instead of the client. The PROXY protocol puts the address of the client into a header in front of the query, and BIND uses the addresses of that header instead of the addresses of the connection, in its log as well ([ISC knowledge base](https://kb.isc.org/docs/proxyv2-support-in-bind-9)).

With `PROXY_PROTOCOL=yes` the configuration gets `listen-on port 19953 proxy plain { any; }`, on the `IPV6` addresses as well when that variable is set, and `allow-proxy` with the entries of `PROXY_TRUSTED_NETWORKS`. Port 9953 stays unchanged for clients that connect directly, such as other containers. What it means for you:

- **Version 2 only.** BIND reads the binary version 2 of the PROXY protocol and no version 1 (same source), so a version 1 header gets no answer. HAProxy sends version 2 with `send-proxy-v2` on its `server` line.
- **DNS over TCP only through HAProxy.** The community edition of HAProxy proxies TCP and HTTP; HAProxy offers UDP load balancing as a module of HAProxy Enterprise only ([HAProxy](https://www.haproxy.com/solutions/udp-load-balancing)). Through such a proxy, clients reach the server over TCP only, while BIND itself accepts the header over UDP as well. A client that asks over UDP needs another path, such as port 9953 published directly.
- **Trusted networks.** The header can name any client address, and BIND takes it from every source in `PROXY_TRUSTED_NETWORKS`. The default covers the private networks, which hold a Docker overlay network, so every container in such a network can claim any client address. Narrow the list to the subnet of the proxy and let nobody but the proxy reach port 19953. A query without header and a header from another source get no answer.
- **Exposed in any case.** The image declares port 19953 whatever `PROXY_PROTOCOL` says, so `docker run -P` publishes it; without `PROXY_PROTOCOL=yes` nothing listens there.
- **Defect reported for BIND 9.20.** ISC issue [#6381](https://gitlab.isc.org/isc-projects/bind9/-/work_items/6381) reports for BIND 9.20.26 and 9.20.27 that BIND takes the address of the header before it checks `allow-proxy`, so that address passes `blackhole` and view checks before the query is rejected. The configuration of this image uses neither; keeping port 19953 reachable for the proxy alone keeps untrusted senders away from that code.

The variables in the environment of the service:

```yaml
services:
  bind:
    image: mwaeckerlin/bind
    environment:
      DEFAULT_IP: 12.34.56.78
      DEFAULT_DOMAINS: domain1.com domain2.com
      PROXY_PROTOCOL: "yes"
      PROXY_TRUSTED_NETWORKS: 10.0.1.0/24
```

The matching HAProxy backend:

```text
backend dns
  mode tcp
  server bind bind:19953 send-proxy-v2
```

## Development

Everything runs through the scripts in `package.json`:

```text
npm run build            build the image from docker-compose.yaml
npm start                build it and run the container in the foreground
npm run start:daemon     the same in the background
npm stop                 stop the container and remove it
npm test                 run every test of this project
```

Each test group is also available separately:

- `npm run test:docs` — every feature carries a test and no test is skipped
- `npm run test:compose` — every port published in `docker-compose.yaml` and in the examples of this README lies on every address of the host unless `BIND_ADDRESS` names one
- `npm run test:image` — the delivered image is headless, unprivileged, carries no key and starts through the init
- `npm run test:config` — the shipped configuration is production-safe, `domains.sh` and the build arguments are read, the variables of the environment reach the configuration written at start, a value that would break out of its line stops the container, an invalid domain name stops the build, and `PROXY_PROTOCOL` and `PROXY_TRUSTED_NETWORKS` reach the configuration or stop the container
- `npm run test:e2e` — eight servers are built and asked: the configuration of this repository, the defaults, every variable with a value of its own, a configuration mounted at run time, one that resolves foreign names under a rate limit, one configured in the environment at start, and two with the PROXY protocol, one that trusts the test client and one that does not

The same questions go to a deployed server, which is how a deployment is checked after the fact:

```sh
npm run test:server -- ns1.example.com
./test.sh ns1.example.com 53
```

The tests read the configuration from `docker-compose.yaml`, so they always measure the configuration this repository describes and never a second copy of it.

The building blocks, the runs and the deployment are described in [ARCHITECTURE.md](ARCHITECTURE.md).
