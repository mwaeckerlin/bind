# Tests

Register of all tests, grouped by kind and sorted by the [FEATURES.md](FEATURES.md) number each test covers. `npm test` runs everything; the guard `tests/docs-contract.sh` fails when a feature has no test entry here or when any test carries a skip/xfail marker — tests are never skipped.

The configuration under test is never written down twice: `tests/run-e2e.sh` reads the build arguments out of `docker-compose.yaml` and hands them to the stack, so the `production` service serves exactly the domains the tests ask for.

The e2e stack (`tests/e2e/`) holds one server per usage: `production` with the configuration of this repository, `defaults` with nothing but the domains and one address, `configured` with every build argument set to a value of its own, `mounted` with an `/etc/bind` that was never built into the image, `recursive` that resolves foreign names under a rate limit, `runtime`, built with a configuration of its own and started with variables in the environment, `proxy`, started with `PROXY_PROTOCOL=yes` and the default trusted networks, and `proxy-untrusted`, built with `PROXY_PROTOCOL=yes` and a trusted network that does not hold the test-runner.

## E2E DNS

pytest asks the servers of the real compose stack over the network.

- **F1** `tests/e2e/test_records.py` › test_domain_address — every configured domain answers with the address of its entry, or with `DEFAULT_IP` where the entry names none.
- **F1** `tests/e2e/test_records.py` › test_domain_name_server — every domain names its name server.
- **F1** `tests/e2e/test_records.py` › test_domain_start_of_authority — the `SOA` record carries the zone, the mailbox and the configured times.
- **F1** `tests/e2e/test_defaults.py` › test_a_domain_from_the_default_list, test_a_domain_that_names_no_address, test_a_domain_that_names_its_address — `DEFAULT_DOMAINS`, a bare name in `DOMAINS` and a name with its own address.
- **F1** `tests/e2e/test_configured.py` › test_default_address, test_domain_with_its_own_address, test_domain_that_names_nothing_but_its_address, test_domain_from_the_default_list.
- **F2** `tests/e2e/test_records.py` › test_subdomains — every default subdomain is a `CNAME` on its domain and resolves to that domain's address.
- **F2** `tests/e2e/test_defaults.py` › test_without_a_subdomain_list_every_name_answers — without `DEFAULT_SUBDOMAINS` the wildcard answers for any name.
- **F2** `tests/e2e/test_configured.py` › test_default_subdomains, test_own_subdomain_list_replaces_the_default_one — a domain with its own list does not get the default one.
- **F3** `tests/e2e/test_records.py` › test_subdomains — a subdomain written as `name=TYPE:value` carries that record and no `CNAME`.
- **F3** `tests/e2e/test_configured.py` › test_subdomain_on_its_own_address, test_subdomain_with_an_address_of_the_sixth_version, test_subdomain_that_points_at_another_domain — `A`, `AAAA` and `CNAME` on a subdomain.
- **F4** `tests/e2e/test_records.py` › test_free_form_records — every free form record of every domain is read out of the configuration and asked for.
- **F4** `tests/e2e/test_configured.py` › test_free_form_text_record, test_free_form_mail_record — a `TXT` and an additional `MX` record with their tabulators.
- **F5** `tests/e2e/test_records.py` › test_domain_mail_server — every domain answers `MX 10` with the name in `MAILSERVER`.
- **F5** `tests/e2e/test_defaults.py` › test_without_a_mail_server_the_domain_is_its_own — without the variable the domain itself is the mail server.
- **F5** `tests/e2e/test_configured.py` › test_mail_server_of_every_domain.
- **F5** `tests/e2e/test_runtime.py` › test_the_mail_server_given_at_start — `MAILSERVER` in the environment reaches every zone.
- **F6** `tests/e2e/test_records.py` › test_domain_time_to_live, test_domain_start_of_authority — time to live, serial, refresh, retry, expire and negative cache time.
- **F6** `tests/e2e/test_defaults.py` › test_default_time_to_live, test_default_times_of_the_zone, test_the_serial_is_the_build_time — the documented defaults.
- **F6** `tests/e2e/test_configured.py` › test_serial_number, test_times_of_the_zone, test_time_to_live — each value set to one of its own.
- **F7** `tests/e2e/test_transfer.py` › test_the_secondary_receives_the_whole_zone — from the address in `TRANSFER` the whole zone arrives, record by record.
- **F7** `tests/e2e/test_transfer.py` › test_every_configured_zone_can_be_pulled, test_a_zone_that_does_not_exist_is_not_transferred.
- **F7** `tests/e2e/test_hardening.py` › test_the_zone_transfer_is_refused — without `TRANSFER` the same request is refused.
- **F8** `tests/e2e/test_hardening.py` › test_recursion_is_refused, test_a_foreign_zone_is_not_answered, test_the_version_is_not_disclosed.
- **F12** `tests/e2e/test_transport.py` › test_the_same_answer_over_both_transports — the same query over UDP and over TCP.
- **F13** `tests/run-e2e.sh` › log level — the `production` server at the default level writes no line per query, the `configured` server with `SEVERITY=info` writes one.
- **F14** `tests/e2e/test_mounted.py` › test_the_mounted_zone_answers, test_its_subdomain_answers, test_its_mail_server_answers, test_the_zone_built_into_the_image_is_gone — the mounted configuration replaces the built one completely.
- **F15** `tests/e2e/test_recursion.py` › test_without_the_variable_a_foreign_name_is_refused, test_with_the_variable_a_foreign_name_is_accepted, test_the_recursive_server_still_answers_its_own_zone — a foreign name is answered `REFUSED` without `RECURSION` and attempted with it, and the server keeps serving its own zones.
- **F16** `tests/e2e/test_recursion.py` › test_without_the_variable_every_answer_is_sent, test_with_the_variable_identical_answers_are_limited — sixty identical queries get sixty answers without `RATE_LIMIT` and fewer with it, while the server still answers.
- **F18** `tests/e2e/test_runtime.py` › test_a_domain_given_at_start_answers, test_a_domain_given_at_start_with_its_own_address, test_its_subdomain_and_free_form_record — `DOMAINS` from the environment, with the address of the build where the entry names none.
- **F18** `tests/e2e/test_runtime.py` › test_the_subdomains_of_the_build_stay_the_default, test_the_time_to_live_of_the_build_stays_the_default — what the environment does not name keeps the value of the build.
- **F18** `tests/e2e/test_runtime.py` › test_the_domains_of_the_build_are_replaced, test_the_serial_is_the_start_time — the domain of the build is gone, the serial is a time.
- **F19** `tests/e2e/test_records.py` › test_domain_name_server — without `NAMESERVER` every domain is its own name server.
- **F19** `tests/e2e/test_runtime.py` › test_the_name_server_given_at_start — `NAMESERVER` in the environment reaches every zone.
- **F20** `tests/e2e/test_records.py` › test_domain_start_of_authority — without `HOSTMASTER` the mailbox is `root.<domain>`.
- **F20** `tests/e2e/test_runtime.py` › test_the_hostmaster_given_at_start — `HOSTMASTER` in the environment reaches every `SOA` record.
- **F23** `tests/e2e/test_proxy.py` › test_a_version_2_header_over_tcp_is_answered, test_a_version_2_header_over_udp_is_answered — on port 19953 of `proxy` a query behind a PROXY protocol version 2 header naming the client 203.0.113.7, sent from the test-runner inside the default trusted networks, is answered over TCP and over UDP.
- **F23** `tests/e2e/test_proxy.py` › test_a_version_1_header_is_rejected, test_a_query_without_a_header_is_rejected — a version 1 header over TCP, and a query without header over TCP and UDP, get no answer on port 19953, while the connection itself is accepted.
- **F23** `tests/e2e/test_proxy.py` › test_a_version_2_header_from_an_untrusted_source_is_rejected — `proxy-untrusted`, built with `PROXY_TRUSTED_NETWORKS=192.0.2.0/24`, gives a valid version 2 header from the test-runner no answer over TCP or UDP.
- **F23** `tests/e2e/test_proxy.py` › test_port_9953_answers_without_a_header_beside_the_proxy_port — while port 19953 answers behind a header, port 9953 of the same server answers without one over UDP and TCP.
- **F23** `tests/e2e/test_proxy.py` › test_without_the_switch_port_19953_is_closed — `defaults` refuses a connection to port 19953, while `proxy` accepts one on the same port.
- **F23** `tests/run-e2e.sh` › proxy client address — the query log of `proxy` names the client 203.0.113.7 of the version 2 header for the query of `proxy.example`.

## Config contract (`tests/config-contract.sh`)

Reads the configuration out of the shipped image and builds the cases that must not become an image.

- **F8** `tests/config-contract.sh` › recursion_off, no_transfer, version_hidden, no_control_channel — the four hardening settings stand in the configuration the image ships.
- **F1** `tests/config-contract.sh` › zones_configured, master_zones — the image carries master zones.
- **F9** `tests/config-contract.sh` › refuses_a_path, refuses_a_name_with_a_space, refuses_a_name_with_a_quote, refuses_a_name_with_two_dots — each build ends with «invalid domain name», while accepts_an_ordinary_name builds.
- **F9** `tests/config-contract.sh` › refuses_at_start_domain_name_path — an invalid domain name in the environment stops the container.
- **F11** `tests/config-contract.sh` › address_from_domains_sh, mailserver_from_domains_sh, subdomains_from_domains_sh — the configuration is taken from `domains.sh` as well; the build arguments are what every service of the e2e stack is built with.
- **F12** `tests/config-contract.sh` › service_port — the server listens on port 9953.
- **F18** `tests/config-contract.sh` › domains_from_environment, environment_recursion_off — a container started with `DOMAINS` and `DEFAULT_IP` writes that zone, with the hardened options.
- **F18** `tests/config-contract.sh` › refuses_at_start_ttl_with_a_directive, refuses_at_start_severity_unknown, refuses_at_start_recursion_with_brace, refuses_at_start_ipv6_with_a_line, refuses_at_start_hostmaster_with_space, refuses_at_start_nameserver_with_quote — a value that would add a directive or is no value of its variable stops the container with a message that names the variable.
- **F19** `tests/config-contract.sh` › nameserver_default, nameserver_from_build_argument, environment_nameserver_default, nameserver_from_environment — `NS @` without the variable, the name with it, in the build and at start.
- **F20** `tests/config-contract.sh` › hostmaster_default, hostmaster_from_build_argument, environment_hostmaster_default, hostmaster_from_environment — `root.<domain>` without the variable, the mailbox with it, in the build and at start.
- **F21** `tests/config-contract.sh` › ipv6_default, ipv6_from_build_argument, environment_ipv6_default, ipv6_from_environment — `listen-on-v6 { none; }` without the variable, `listen-on-v6 port 9953 { any; }` with `IPV6=any`, in the build and at start.
- **F23** `tests/config-contract.sh` › proxy_off_by_default, environment_proxy_off_by_default, proxy_no_keeps_the_service_port, proxy_no_from_environment — without `PROXY_PROTOCOL`, and with `PROXY_PROTOCOL=no` at start, the configuration has no port 19953 and no `allow-proxy`.
- **F23** `tests/config-contract.sh` › proxy_from_build_argument, proxy_ipv6_from_build_argument, proxy_keeps_the_service_port, trusted_networks_from_build_argument — the build arguments `PROXY_PROTOCOL=yes`, `PROXY_TRUSTED_NETWORKS=192.0.2.1,2001:db8::/32` and `IPV6=any` give `listen-on port 19953 proxy plain`, the same on IPv6, an unchanged `listen-on port 9953` and `allow-proxy { 192.0.2.1; 2001:db8::/32; }`, which `named-checkconf` of the build accepts.
- **F23** `tests/config-contract.sh` › proxy_from_environment, environment_proxy_keeps_the_service_port, trusted_networks_default, proxy_ipv6_default, trusted_networks_from_environment — `PROXY_PROTOCOL=yes` at start opens port 19953 for IPv4 only, keeps port 9953, trusts the three private networks by default and the comma-separated list of `PROXY_TRUSTED_NETWORKS`, spaces after the comma included.
- **F23** `tests/config-contract.sh` › refuses_at_start_proxy_protocol_unknown, refuses_at_start_trusted_networks_with_brace, refuses_at_start_trusted_networks_prefix_too_long, refuses_at_start_trusted_networks_no_address, refuses_at_start_trusted_networks_a_name, refuses_at_start_trusted_networks_empty_entry, refuses_at_start_trusted_networks_empty_prefix, refuses_at_start_trusted_networks_ipv6_prefix_too_long — a switch other than `yes` or `no`, a brace, a prefix length above 32, an octet above 255, a host name, an empty entry, an empty prefix length and an IPv6 prefix length above 128 stop the container with a message that names the variable.

## Image contract (`tests/image-contract.sh`)

- **F10** `tests/image-contract.sh` › no_sh, no_bash, no_busybox, no_perl, no_package_manager, unprivileged_user — no shell, no interpreter, no package manager, and the image runs as `somebody`.
- **F8** `tests/image-contract.sh` › no_control_key — the generated `rndc.key` is not in the image.
- **F11** `tests/image-contract.sh` › holds_the_server, holds_the_configuration — `named` and the generated `named.conf` are in the image.
- **F12** `tests/image-contract.sh` › service_ports — 9953 is exposed for UDP and for TCP.
- **F23** `tests/image-contract.sh` › service_ports — 19953 is exposed for UDP and for TCP beside 9953.
- **F18** `tests/image-contract.sh` › holds_the_init, holds_named_checkconf, holds_the_runtime_directory, records_the_build_values, init_entrypoint — the image starts through the init, carries the check and the directory the configuration is written to at start, and the values of the build.

## Compose contract (`tests/compose-contract.sh`)

- **F22** `tests/compose-contract.sh` › docker-compose_ports_bind_address, readme_example_ports_bind_address, selftest_fixed_address_detected — every port published in `docker-compose.yaml` and in the YAML examples of the README starts with `${BIND_ADDRESS:+${BIND_ADDRESS:-}:}`, and an entry without it or with a fixed default address is detected.
- **F22** `tests/compose-contract.sh` › docker-compose_rendered_every_address, docker-compose_renders_without_warning, docker-compose_rendered_bind_address — `docker compose config` renders without a warning, and it renders every port of `docker-compose.yaml` without a host address when `BIND_ADDRESS` is unset or empty, which Docker publishes on every IPv4 and IPv6 address, and with exactly the address that `BIND_ADDRESS` names when it is set.

## Docs contract (`tests/docs-contract.sh`)

- **F1** to **F23** `tests/docs-contract.sh` › unique_feature_numbers, every_feature_tested, no_dangling_references, no_skipped_tests — every feature of `FEATURES.md` carries an entry here, every number used here exists as a feature, no number is defined twice and no test is skipped.
- **F18** `tests/docs-contract.sh` › documented_<variable> — every variable the init reads is a build argument, is handed over by `generate-configuration.sh` and has an entry in README.md.

## Workflow contract

- **F17** `tests/pipeline-contract.sh` › test_reads_built_image — no npm script named `test` or `test:*`, no pre or post script and no script they call with `npm run` builds an image, so the test step of the pipeline tests the image of its build step (regression: `npm run build` inside `test:image` built the image a second time and resolved its parent images again).
- **F17** `tests/workflow-contract.sh` of `mwaeckerlin/scratch` — the reusable workflow selects exactly the images a repository publishes; this repository calls it from `.github/workflows/docker.yml`.

## Runner contracts

These contracts check the test tools with synthetic Docker results; they do not replace the real image and E2E checks. Run them with `npm run test:ownership`.

### Stack cleanup

- `tests/stack-ownership.sh` checks the actual runner and cleanup helpers with a fake Docker command. Failed container, volume or network listings, foreign owners, missing owner labels and mixed ownership leave the stack untouched. The volume/network cases include stacks with no containers and a successful cleanup control for owned resources. A held lock prevents a second invocation from changing the stack.
- `tests/stack-ownership.sh` checks that failed initial cleanup stops startup, successful cleanup preserves a successful result, failed final cleanup makes a successful run fail, and an existing failure keeps its exit status. Image lookup failure is distinct from a successful empty listing; cleanup removes only the test image tags it owns.

### Private image checks

- `tests/private-image.sh` builds the product under a private tag derived from the checkout path and holds a lock from build through contract execution and cleanup. Contract commands inspect, create and run that tag. The ownership suite checks the selected image identity, cleanup failures and lock contention; the E2E stack uses its own private images.
- `a_failed_build_that_created_the_tag_removes_it` and `a_failed_lookup_before_the_build_builds_nothing` check registration of the attempted tag before the build. `a_tag_that_existed_before_with_the_same_id_stays` and `a_tag_that_the_build_changed_is_removed` distinguish an unchanged pre-existing image from a tag changed by the build.
- `every_transient_container_carries_the_owner_the_machine_and_the_run_label` checks container commands in the image contract. `a_signal_during_the_contract_removes_the_containers_of_the_run_by_label_and_id_and_the_image` checks that cleanup selects the invocation's containers by their unique run label and removes them by full container ID, then removes the private image.
- `a_failed_lookup_at_the_cleanup_fails_a_green_script_and_removes_nothing` and `a_failed_lookup_at_the_cleanup_keeps_the_status_of_a_red_script` check lookup failures and result preservation. `a_sweep_that_cannot_list_the_containers_fails_a_green_script` and `a_sweep_whose_removal_fails_fails_a_green_script` cover failed container listing and removal.
- `a_signal_during_the_build_removes_the_private_image_and_keeps_the_status` checks TERM during a running build. `a_second_signal_during_the_cleanup_does_not_end_it_and_keeps_the_lock_and_the_status` uses nested timeouts to send TERM during a contract and another TERM during removal. It requires completed removal, the image lock held before and after the second signal, the lock free afterwards and exit `143`.
- `an_int_during_the_build_removes_the_private_image_and_exits_with_130` and `an_int_during_the_contract_removes_the_containers_of_the_run_and_the_image_and_exits_with_130` require exit `130` and private-image cleanup after INT during a build or a selected `--entrypoint` probe. The contract case also requires a sweep by the invocation's label and removal by full container ID.
- `a_second_int_during_the_cleanup_does_not_end_it_and_keeps_the_lock_and_the_status` sends INT during a contract and another INT during removal. It requires completed removal, the image lock held before and after the second INT, the lock free afterwards and exit `130`.
- `a_foreign_tag_of_the_same_family_is_neither_looked_up_nor_removed_while_the_own_tag_is_removed` retains the synthetic `:check-0000beef` tag, records no lookup or removal of that reference and requires removal of the invocation's own private tag.

The private-image handlers exit `130` for INT and `143` for TERM after the running foreground command returns. Cleanup ignores both signals until it finishes. The signal cases exercise TERM and INT with synthetic Docker commands. Image lookup or removal during the controlled build delay leaves an `early` marker and fails the case. The contract cases require the delayed probe's start marker; a container sweep before its `FAKE_RUN_DONE` marker also fails. Each `_wrapped` invocation uses a separate lock directory.

### Helper users

- `tests/helper-user-contract.sh`, run by `npm run test:helpers`, checks helper Dockerfiles and configured Compose user values, including an explicit root override of an otherwise unprivileged image. The generator fixture and DNS test client run without root.

### DNS and generator checks

- The ownership contract checks the DNS subnet retry after an overlap, the transfer-client address derived from the selected subnet, and the owner labels on network probes. A conflicting or foreign network is preserved; a successful probe removes only its own network ID. Cleanup also checks the private generator image reference against its recorded pre-build identity.
- `an_interruption_after_the_generator_build_removes_the_generator_image` and `an_interruption_after_the_fixture_build_removes_the_fixture_before_the_generator_image` check TERM after each helper build. They require the delayed helper command's start marker and reject a sweep before its completion marker. The generator and unprivileged fixture tags are registered before their builds. Normal exit and interruption use the same cleanup: each reference is compared with its recorded pre-build image ID. An unchanged pre-existing reference stays; a new or changed reference is removed, with the fixture processed before the generator.
- `a_failed_partial_fixture_build_leaves_no_helper_image`, `a_failed_partial_generator_build_leaves_no_helper_image` and `a_successful_run_removes_the_fixture_before_the_generator_image_and_nothing_else` check partial-build failures and cleanup after the script ends. The last case checks removal order and absence of the two helper tags; its synthetic Docker results do not establish a successful product configuration check.
- `a_normal_completion_keeps_helper_images_that_existed_before_with_the_same_id` checks that both pre-existing helper references remain when their builds leave the recorded image IDs unchanged, with no image-removal call. `a_normal_completion_removes_helper_images_whose_id_the_build_changed` checks removal of both references after their builds change those IDs, fixture first. These cases exercise the configuration script's normal EXIT cleanup with synthetic Docker results.
- **F10** `tests/stack-ownership.sh` exercises Docker statuses `127`, `126`, `125` and `0` through the interpreter probes of `tests/image-contract.sh`. Only `127` proves absence; a runnable program or a failed probe fails the headless check.

Run the full regression with `npm test`; individual groups have their own package.json scripts.
