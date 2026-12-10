- 2026-12-11 **1.0.8**
    - `PROXY_PROTOCOL=yes` opens port 19953 beside port 9953, over UDP and TCP, for a proxy such as HAProxy with `send-proxy-v2`: the server answers there only a query behind a PROXY protocol version 2 header from an address in `PROXY_TRUSTED_NETWORKS`, by default the private networks, and logs the client address of the header instead of the address of the proxy. Port 9953 stays as it was, and without the variable port 19953 stays closed. BIND reads version 2 only, and HAProxy's community edition carries DNS over TCP only; the README names both and how to narrow the trusted networks

- 2026-12-01 **1.0.7**
    - `npm test` no longer builds the product image before its checks, which build their own private test image; the extra build resolved the parent images again and could build the whole image a second time in the pipeline

- 2026-12-01 **1.0.6**
    - Runner contracts now cover INT during builds and probes, repeated INT during cleanup and preservation of an unrelated private tag. The signal checks also detect cleanup during their simulated command delay.

- 2026-12-01 **1.0.5**
    - Private-image cleanup records attempted tags before building, preserves unchanged pre-existing images and removes containers by run label and full ID. Lookup or removal failures make a successful check fail.
    - Private-image checks preserve INT status `130` and TERM status `143` through cleanup. Cleanup keeps its lock and finishes despite repeated signals; contract cases exercise TERM during builds, checks and removal.
    - The configuration contract uses the same image cleanup after normal exit and interruption, including failed builds. It records generator and fixture references before building, retains references with unchanged pre-existing image IDs and removes new or changed references, fixture first.
    - Test cleanup also verifies ownership of idle volumes and networks. Resources without matching ownership are retained and make the test run fail.
    - Publication diagrams show the run-specific architecture tags and explain that these staging tags remain in the registry. Runtime tags keep their existing names.
    - Test runners use private image tags and ownership-checked stacks, preserve foreign resources and report cleanup failures. DNS fixtures run without root, subnet retries keep transfer addresses consistent, and network probes and generator images are cleaned up by their owner.
    - Interpreter absence is accepted only on Docker exit `127`; failed probes no longer pass the headless contract.
    - The individual-record build example identifies the shell variable passed as a build argument.

- 2026-12-01 **1.0.4**
    - Documentation explains configuration precedence and individual records, corrects the scope of zone transfers, and states that authoritative answers can also be used for reflection

- 2026-11-30 **1.0.3**
    - `BIND_ADDRESS` limits the DNS port that the compose file of this repository and the examples of the README publish to one address of the host, `127.0.0.1` for the local machine alone; without it the port stays on every address, IPv4 and IPv6, as before
    - The architecture of the image is described in `ARCHITECTURE.md`, with diagrams of its context, its building blocks and its publication

- 2026-10-22 **1.0.2**
    - The published image is configured without a build of your own: every variable of the build is also read from the environment when the container starts. A variable given there replaces the value of the build, every other value stays as the build set it, and without any variable the server runs on the configuration of the build or of a mounted `/etc/bind`, as before
    - `NAMESERVER` names the name server of every zone and `HOSTMASTER` the responsible mailbox of the `SOA` record; without them the domain stays its own name server and the mailbox stays `root.<domain>`
    - `IPV6` lets the server listen on IPv6 as well; without it, it listens on IPv4 only, as before
    - A value that would add a directive of its own to the configuration, or that is no value of its variable, stops the build or the start with a message that names the variable

- 2026-10-02 **1.0.1**
    - The image is published for amd64 and arm64 under one tag, built and published automatically on every change and every week
    - The server looks foreign names up where `RECURSION` names who may ask — an address, a network or `any` for everybody; without the variable it answers for its own zones only, as before. The README names what comes with it: reflection with a forged sender address, cache poisoning, and your own traffic
    - `RATE_LIMIT` limits how many identical answers one client prefix gets per second, which is what caps the server's contribution to an attack on somebody else; recommended `10` on a public server, unset there is no limit
    - `TRANSFER`, the permission for a secondary server to pull the zones, is documented with what an open transfer gives away — the complete list of every zone, subdomain and address — and with the limit that the permission is an address and not a shared key

- 2026-09-16 **1.0.0**
    - The server answers for its own zones only: recursion is switched off, so the image can no longer be used as an open resolver or to amplify an attack
    - Zone transfers are refused unless a secondary server is named in `TRANSFER`, so the complete list of domains and hosts cannot be fetched
    - The bind version is no longer disclosed, and the remote control channel is switched off
    - The control key the build generates is deleted instead of shipped — it no longer lies in a layer of the published image
    - The mail server of the `MX` record is configurable again: `MAILSERVER` now reaches the configuration, so all domains can deliver their mail to one host instead of to themselves
    - The image builds again with the current base image, where the ownership of the configuration directories was set in a form that is no longer accepted
    - A domain name that is not a domain name stops the build before it reaches a file name or the server configuration
    - The service answers over TCP as well, which a large answer and a zone transfer need
    - `npm test` runs the whole suite: what the image contains, what its configuration says, and four servers asked record by record — the configuration of this repository, the defaults, every variable with a value of its own, and a configuration mounted at run time; `./test.sh <server>` asks a deployed server the same questions
    - The log level `SEVERITY` is documented, and what the image does is written down in `FEATURES.md`, which test covers it in `TESTS.md`
