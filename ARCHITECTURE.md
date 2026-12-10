# mwaeckerlin/bind architecture

| Entry | Value |
| --- | --- |
| Subject | Image `mwaeckerlin/bind`, its configuration and its build |
| Reader | Administrator, developer |
| Basis | Source, [FEATURES.md](FEATURES.md) and [TESTS.md](TESTS.md) of this repository |
| Date | 2026-12-01 |

## 1. Introduction and Goals

The image runs an authoritative DNS server for the zones its administrator lists, configured at build time or at the start of the container.

### 1.1 Requirements overview

Every domain of `DOMAINS` and `DEFAULT_DOMAINS` gets a zone with `SOA`, `NS`, `A` and `MX` records, default subdomains, own records and free form lines (F1 to F7, F19 to F21). The configuration is generated in the build and can be replaced at start through the environment or a mounted `/etc/bind` (F11, F14, F18). The server answers for its own zones only, refuses transfers, hides its version and validates every value (F8, F9, F15, F16). The delivered image is [headless](#headless) and listens on port 9953 for UDP and TCP, which the compose file publishes on every address of the host unless `BIND_ADDRESS` names one (F10, F12, F13, F22), published for amd64 and arm64 (F17). With `PROXY_PROTOCOL=yes` it also listens on port 19953 behind a [proxy](#proxy) that sends PROXY protocol version 2 (F23).

### 1.2 Quality goals

| Priority | Goal | Meaning here |
| --- | --- | --- |
| 1 | Security | No open resolver, no open transfer, no secret in an image layer, no value that adds a directive |
| 2 | Correctness | A configuration that `named-checkconf` refuses never starts |
| 3 | Minimal runtime | Only the server, the check, the init and their libraries are in the image |

### 1.3 Stakeholders

| Role | Expectation |
| --- | --- |
| Administrator | Lists domains and addresses once, starts the image without a build of his own, reads the log |
| Client | Gets authoritative answers over UDP and TCP |
| Secondary server | Pulls the zones from the address named in `TRANSFER` |
| Developer | Changes the image and runs `npm test` |

## 2. Architecture Constraints

### 2.1 Technical constraints

The [DNS server software](#dns-server-software) is the package `bind` of the [package distribution](#package-distribution), installed in a [build stage](#build-stage) on `mwaeckerlin/very-base`. The delivered image starts from the [runtime base](#runtime-base) and has no shell, so the configuration at start is written by a compiled program, `init.cpp`. The server runs as the unprivileged user of the [runtime base](#runtime-base) and listens on port 9953, and with `PROXY_PROTOCOL=yes` on port 19953 as well.

### 2.2 Organisational constraints

The rules of the image family apply to every image of this repository: `master` is the only branch, a version number is never written into a Dockerfile, a setting of the operator is an environment variable with a default, and every image is built and published by the reusable workflow `docker-image.yml` of `mwaeckerlin/scratch`.

## 3. Context and Scope

The image is one container; what it answers is decided by its configuration.

### 3.1 Business context

![Business context](architecture-context.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml architecture-context
left to right direction
actor "Administrator" as admin
package "mwaeckerlin" {
  component "mwaeckerlin/bind" as bind
}
package "Clients" {
  node "Resolver or client" as client
  node "Secondary server" as secondary
}
package "Container registry" {
  artifact "[[#container-registry mwaeckerlin/bind]]" as image
}
admin --> bind : variables, domains.sh,\n/etc/bind volume
client --> bind : DNS query
secondary --> bind : zone transfer
image --> bind : docker pull
@enduml
```

</details>

### 3.2 Technical context

| Interface | Protocol or form | Direction | Features |
| --- | --- | --- | --- |
| Port 9953 | DNS over UDP | in | F1 to F6, F12 |
| Port 9953 | DNS over TCP, zone transfer | in | F7, F12 |
| Port 19953 | PROXY protocol version 2 header, then DNS over UDP or TCP, from `PROXY_TRUSTED_NETWORKS` only | in | F23 |
| Environment at start | variables of F18 | in | F18 |
| Build arguments, `domains.sh` | shell variables | in | F11 |
| Volume `/etc/bind` | `named.conf` and zone files | in | F14 |
| Standard output | log of `named` | out | F13 |

## 4. Solution Strategy

- The build writes the configuration with `generate-configuration.sh` from `domains.sh` and the build arguments, and `named-checkconf -z` checks it before the image is written.
- At start the static program `init` reads the same variables from the environment. When one is non-empty, it writes the configuration into `/run/bind`, checks it and starts `named` on it; otherwise `named` runs on `/etc/bind`.
- Every security default is written explicitly into `named.conf`: no recursion, no transfer, no version, no control channel.
- Only `named`, `named-checkconf`, `init` and their libraries are copied into the [runtime base](#runtime-base).

## 5. Building Block View

### 5.1 Whitebox of the image

![Building blocks](architecture-building-blocks.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml architecture-building-blocks
package "mwaeckerlin" {
  package "Build stages" {
    component "stage init\ng++ init.cpp" as init
    component "stage named\n$PKG_INSTALL bind" as named
    component "generate-configuration.sh\ndomains.sh" as gen
  }
  package "Delivered image" {
    component "/usr/bin/init" as rinit
    component "named\nnamed-checkconf" as rnamed
    artifact "/etc/bind\n/run/bind" as conf
  }
}
package "Package distribution" {
  artifact "[[#package-distribution package bind]]" as pkg
}
pkg --> named
init --> rinit
gen --> conf
named --> rnamed
rinit --> conf : writes at start
rinit --> rnamed : execv
@enduml
```

</details>

| Block | Responsibility | Source |
| --- | --- | --- |
| `init` | Validates the variables, writes and checks the configuration at start, starts `named` | `init.cpp` |
| `generate-configuration.sh` | Writes `named.conf` and the zones in the build | `generate-configuration.sh`, `domains.sh` |
| `named`, `named-checkconf` | Answer queries, check the configuration | [DNS server software](#dns-server-software) |

## 6. Runtime View

### 6.1 Start

1. `init` reads the variables of F18 from the environment and refuses a value that is not what its variable accepts, with a message that names the variable.
2. Without any variable it starts `named` on `/etc/bind/named.conf`, the configuration of the build or of the mounted volume.
3. With at least one non-empty configuration variable, it merges those non-empty values over the stored build values, writes `/run/bind`, runs `named-checkconf -z` and starts `named` on that configuration.

### 6.2 Query

A client sends a query to port 9953 over UDP. `named` answers from its zones; a name outside them is refused unless `RECURSION` names the client. An answer too large for a datagram is fetched again over TCP.

### 6.3 Zone transfer

A secondary server at the address of `TRANSFER` requests `AXFR` over TCP and receives the whole zone; `named` notifies it when a zone changes. Every other address is refused.

### 6.4 Query through a proxy

A [proxy](#proxy) in `PROXY_TRUSTED_NETWORKS` connects to port 19953 and sends a PROXY protocol version 2 header with the address of the client, then the query. `named` answers to the proxy and logs the address of the header as the client. A query without header, a version 1 header and a header from another source get no answer.

## 7. Deployment View

The image is built and published by the workflow of the family and runs as one container.

### 7.1 Build and publication

A push to `master`, a manual start and the hourly check start `.github/workflows/docker.yml`, which calls the reusable workflow `docker-image.yml` of `mwaeckerlin/scratch`. The workflow builds every image of the compose file on one runner of the [source hosting and CI](#source-hosting) per architecture, amd64 and arm64, runs `npm test` there, pushes the tested image under an architecture tag to the [container registry](#container-registry) and then joins the architectures under the tags `latest`, `YYYYMMDD`, `<version>` and `<version>-YYYYMMDD`, the version read from `package.json`. The hourly check builds only when a parent image or a download changed, or when the published image is a week old.

Architecture tags include the GitHub run ID: `latest-run<run-id>-amd64` and `latest-run<run-id>-arm64`. Other image variants use the same pattern. These staging tags remain in the registry after publication; the published runtime tags keep their existing names.

![Build and publication](architecture-deployment.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml architecture-deployment
left to right direction
package "mwaeckerlin" {
  artifact "Dockerfile\ndocker-compose.yml" as src
  component "docker-image.yml\nof mwaeckerlin/scratch" as wf
}
package "Source hosting and CI" {
  node "[[#source-hosting runner amd64]]" as amd64
  node "[[#source-hosting runner arm64]]" as arm64
}
package "Container registry" {
  artifact "[[#container-registry mwaeckerlin/bind]]\nlatest, <version>, YYYYMMDD" as img
}
src --> wf : push to master,\nhourly check
wf --> amd64 : build, npm test
amd64 --> img : latest-run<run-id>-amd64
wf --> arm64 : build, npm test
arm64 --> img : latest-run<run-id>-arm64
@enduml
```

</details>

### 7.2 Operation

| Element | Value |
| --- | --- |
| Port | 9953 UDP and TCP, published on every address of the host, or on the one address `BIND_ADDRESS` names; with `PROXY_PROTOCOL=yes` also 19953 UDP and TCP, for the [proxy](#proxy) alone |
| Volume | `/etc/bind`, optional, replaces the configuration of the build |
| User | `somebody` of the [runtime base](#runtime-base) |
| Network | the network the clients reach the container on |
| Secret | none; the generated control key `rndc.key` is removed in the build |

## 8. Cross-cutting Concepts

### 8.1 Security

Every domain name is checked for letters, digits, dot and hyphen before it becomes a file name, and every other value against what its directive accepts, in the build and at start (F9, F18). Recursion, the rate limit and port 19953 are switched on only by their variables (F15, F16, F23); a PROXY header counts only from `PROXY_TRUSTED_NETWORKS`. The image runs unprivileged and carries no shell.

### 8.2 Configuration

The build sources `domains.sh` after receiving the build arguments. An unconditional assignment in that file overrides the argument; a conditional assignment can preserve it. At startup, each non-empty environment value overrides its stored build value; an empty or omitted value retains it. A mounted `/etc/bind` applies when every configuration variable is empty or absent. The serial is the moment the configuration is written unless `SERIAL` names one.

### 8.3 Tests

`npm test` runs the docs contract, the compose contract, the image contract, the configuration contract and eight servers of the e2e stack in `tests/e2e/`, which a pytest client asks record by record; `npm run test:server -- <server>` asks a deployed server the same questions. [TESTS.md](TESTS.md) lists every test with its feature.

## 9. Architecture Decisions

### 9.1 Port 9953

The server uses unprivileged port 9953 inside the container. An operator can publish it on host port 53 through the deployment's port mapping.

### 9.2 Build-time and start-time configuration

A built configuration makes the image the complete description of the zones; the environment at start lets the published image serve other zones without a build of its own (F18).

### 9.3 No shared key for transfers

The generated configuration permits transfers by address only (F7, 11.2), and the image exposes no runtime `TSIG` variable. An operator can provision keys and TSIG directives through a mounted `/etc/bind`; all startup configuration variables must be empty or absent for that configuration to apply.

### 9.4 Compiled init

The configuration at start needs a program, and a shell would break the [headless](#headless) image; `init.cpp` is compiled statically in its own [build stage](#build-stage).

### 9.5 PROXY protocol on a port of its own

A listener with the PROXY protocol answers no query without header, and containers in the same network ask the server directly. Port 9953 therefore stays without header, and the PROXY protocol gets port 19953, the existing port plus 10000, as in the other images of the family. BIND reads version 2 only.

## 10. Quality Requirements

### 10.1 Quality scenarios

| Scenario | Expected result | Test |
| --- | --- | --- |
| A foreign name is asked | `REFUSED` | `test_hardening.py`, `test_recursion.py` |
| A transfer from an unknown address | refused | `test_hardening.py` |
| `TTL` carries a directive at start | the container stops and names `TTL` | `tests/config-contract.sh` |
| A shell is looked for in the image | none found | `tests/image-contract.sh` |

## 11. Risks and Technical Debt

Where an operator decides a risk, the README names it as well.

### 11.1 Security fixes of the server

The [DNS server software](#dns-server-software) comes from the rolling package of the [package distribution](#package-distribution); a fix reaches a running server only with the next build and deployment, at the latest after the seven days of the hourly check.

### 11.2 Transfer by address

The permission of `TRANSFER` is an address; on a network that is not under control, the address can be forged.

### 11.3 Deploy script outside the pipeline

`deploy.sh` tags the repository and deploys with `kubectl`, outside the npm scripts and the workflow; whether it stays is open in [TODO.md](TODO.md).

## 12. Glossary

### 12.1 Terms

| Term | Meaning |
| --- | --- |
| <a id="headless"></a>Headless | The delivered image carries no shell, no interpreter and no package manager, only the program it runs and its libraries |
| <a id="build-stage"></a>Build stage | A `FROM` stage of the Dockerfile that compiles or collects files and is not part of the delivered image |
| <a id="runtime-base"></a>Runtime base | `mwaeckerlin/scratch`, the empty image with the users of the family that every delivered image of the family starts from |

### 12.2 Logical designations

| Logical designation | Description | Company in the UK | Company in Switzerland |
| --- | --- | --- | --- |
| <a id="source-hosting"></a>Source hosting and CI | Holds the git repository and runs the workflow on its runners for amd64 and arm64 | GitHub, Inc. | GitHub, Inc. |
| <a id="container-registry"></a>Container registry | Serves the published images and the parent images a build pulls | Docker, Inc. | Docker, Inc. |
| <a id="dns-server-software"></a>DNS server software | The program `named` and its check `named-checkconf` | Internet Systems Consortium, Inc. | Internet Systems Consortium, Inc. |
| <a id="proxy"></a>Proxy | Forwards connections from outside to port 19953 with a PROXY protocol version 2 header, such as HAProxy with `send-proxy-v2` | HAProxy Technologies, LLC | HAProxy Technologies, LLC |
| <a id="package-distribution"></a>Package distribution | Delivers the packages that `$PKG_INSTALL` installs in the build stages on `mwaeckerlin/very-base` | Alpine Linux project, no company | Alpine Linux project, no company |
