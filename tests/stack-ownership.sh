#!/usr/bin/env bash
# Ownership contract of tests/stack.sh, tests/private-image.sh and the runners
# that use them, with a fake `docker` first in PATH: a stack is changed only
# when its containers were listed and every one carries this checkout's owner
# label, only while the lock of the stack is free, a runner starts nothing after
# a cleanup that failed, and a final cleanup that fails turns a green run red
# while a red run keeps its status. The subnet of the stack and the transfer
# address that belongs to it are a candidate that Docker accepted when the
# network was created, also when another checkout chose the same candidate. The
# image for the checks is built, read and removed under the lock of the
# checkout. The fake docker records its calls; no stack is started.
#
# Usage: tests/stack-ownership.sh

set -uo pipefail
ROOT="$(dirname "$(dirname "$(realpath "$0")")")"
OWNER="$(printf '%s' "${ROOT}" | sha256sum | cut -c1-8)"
STACK="bind-e2e"
REPO="bind"
PRODUCT="mwaeckerlin/bind"

PASS=0
FAIL=0
declare -a FAILED_NAMES

_pass() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
_fail() { FAIL=$((FAIL + 1)); FAILED_NAMES+=("$1"); echo "  FAIL  $1: $2"; }

WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT
mkdir "${WORK}/bin" "${WORK}/state"
cat > "${WORK}/bin/docker" << 'FAKE'
#!/usr/bin/env bash
echo "$* [project=${COMPOSE_PROJECT_NAME:-}] [subnet=${E2E_SUBNET:-} transfer=${E2E_TRANSFER:-}]" >> "${FAKE_DOCKER_LOG}"
# the private image of a check: a build creates the tag (FAKE_IMAGE_STATE is the
# directory that holds it), a lookup prints its id, a removal deletes it;
# FAKE_BUILD_ID is the id that a build gives it, FAKE_BUILD_SLEEP lets a build
# last, FAKE_BUILD_FAIL lets it fail after it created the tag, FAKE_CHECK_LS
# lets the lookup fail, or fail from the second one on
if [[ -n "${FAKE_IMAGE_STATE:-}" ]]; then
    # a foreign tag of the same family (FAKE_FOREIGN is the file that stands for it): a
    # lookup or a removal is logged like every call, and a removal deletes the file
    if [[ -n "${FAKE_FOREIGN:-}" && "$*" == *":check-0000beef"* ]]; then
        [[ "$1 $2" != "image rm" ]] || rm -f "${FAKE_FOREIGN}"
        [[ "$1 $2" != "image ls" ]] || cat "${FAKE_FOREIGN}"
        exit 0
    fi
    # a lookup or a removal of an image while a build still lasts: the cleanup did not wait for the build
    if [[ "$1 $2" == "image ls" || "$1 $2" == "image rm" ]] && [[ -f "${FAKE_IMAGE_STATE}/building" ]]; then
        : > "${FAKE_IMAGE_STATE}/early"
    fi
    if [[ "$1" == compose && " $* " == *" build "* && " $* " == *"check-image.yml"* ]]; then
        if [[ -n "${FAKE_BUILD_SLEEP:-}" ]]; then
            : > "${FAKE_IMAGE_STATE}/building"
            command -p sleep "${FAKE_BUILD_SLEEP}"
            rm -f "${FAKE_IMAGE_STATE}/building"
        fi
        printf '%s\n' "${FAKE_BUILD_ID:-img1}" > "${FAKE_IMAGE_STATE}/check"
        [[ "${FAKE_BUILD_FAIL:-}" != fail ]] || exit 1
    fi
    if [[ "$1 $2" == "image ls" ]]; then
        reference=""
        for argument in "$@"; do
            [[ "${argument}" == reference=* ]] && reference="${argument#reference=}"
        done
        if [[ "${reference}" == *":check-${FAKE_OWNER}" ]]; then
            [[ "${FAKE_CHECK_LS:-}" != fail ]] || exit 1
            if [[ "${FAKE_CHECK_LS:-}" == after_first ]]; then
                count=$(cat "${FAKE_IMAGE_STATE}/ls-count" 2> /dev/null || echo 0)
                echo $((count + 1)) > "${FAKE_IMAGE_STATE}/ls-count"
                [[ ${count} -lt 1 ]] || exit 1
            fi
            [[ ! -f "${FAKE_IMAGE_STATE}/check" ]] || cat "${FAKE_IMAGE_STATE}/check"
            exit 0
        fi
    fi
    if [[ "$1 $2" == "image rm" && "$3" == *":check-${FAKE_OWNER}" ]]; then
        [[ "${FAKE_RM:-}" != fail ]] || exit 1
        rm -f "${FAKE_IMAGE_STATE}/check"
        exit 0
    fi
fi
# the helper images of the config contract: with FAKE_HELPER_STATE a build with
# --tag creates the tag with the id FAKE_HELPER_ID, FAKE_HELPER_FAIL (generator or
# fixture) lets that build fail after it created the tag, a lookup prints the id,
# a removal deletes it
if [[ -n "${FAKE_HELPER_STATE:-}" && -n "${FAKE_IMAGE_STATE:-}" ]]; then
    if [[ "$1" == build ]]; then
        tag=""
        previous=""
        for argument in "$@"; do
            [[ "${previous}" == --tag ]] && tag="${argument}"
            previous="${argument}"
        done
        if [[ "${tag}" == *-config-contract || "${tag}" == *-config-contract-unprivileged ]]; then
            printf '%s\n' "${FAKE_HELPER_ID:-helper0001}" > "${FAKE_IMAGE_STATE}/helper-${tag##*:}"
            kind=generator
            [[ "${tag}" != *-unprivileged ]] || kind=fixture
            [[ "${FAKE_HELPER_FAIL:-}" != "${kind}" ]] || exit 1
        fi
    fi
    if [[ "$1 $2" == "image ls" ]]; then
        for argument in "$@"; do
            if [[ "${argument}" == reference=*-config-contract || "${argument}" == reference=*-config-contract-unprivileged ]]; then
                reference="${argument#reference=}"
                [[ ! -f "${FAKE_IMAGE_STATE}/helper-${reference##*:}" ]] || cat "${FAKE_IMAGE_STATE}/helper-${reference##*:}"
                exit 0
            fi
        done
    fi
    if [[ "$1 $2" == "image rm" && ( "$3" == *-config-contract || "$3" == *-config-contract-unprivileged ) ]]; then
        [[ "${FAKE_RM:-}" != fail ]] || exit 1
        rm -f "${FAKE_IMAGE_STATE}/helper-${3##*:}"
        exit 0
    fi
fi
# the sweep of the containers of a run: the listing prints the ids that the case sets
if [[ "$1" == ps && " $* " == *" --quiet "* ]]; then
    # a sweep while the container command of FAKE_RUN_DONE still lasts: the cleanup did not wait for it
    [[ -z "${FAKE_RUN_DONE:-}" || -f "${FAKE_RUN_DONE}" ]] || : > "${FAKE_RUN_DONE}.early"
    [[ "${FAKE_SWEEP:-}" != fail ]] || exit 1
    [[ -z "${FAKE_SWEEP:-}" ]] || printf '%s\n' "${FAKE_SWEEP}"
    exit 0
fi
# a removal that lasts (that of the container named in FAKE_RM_SLEEP_ON), so that a
# second signal arrives while this child is active
if [[ "$1" == rm && -n "${FAKE_RM_SLEEP:-}" && ( -z "${FAKE_RM_SLEEP_ON:-}" || "$*" == *"${FAKE_RM_SLEEP_ON}"* ) ]]; then
    [[ -z "${FAKE_RM_MARK:-}" ]] || : > "${FAKE_RM_MARK}"
    command -p sleep "${FAKE_RM_SLEEP}"
    [[ -z "${FAKE_RM_DONE:-}" ]] || : > "${FAKE_RM_DONE}"
fi
# a run or a create that lasts, so that a signal arrives while this child is active
if [[ ( "$1" == run || "$1" == create ) && -n "${FAKE_RUN_SLEEP:-}" && ( -z "${FAKE_RUN_SLEEP_ON:-}" || "$*" == *"${FAKE_RUN_SLEEP_ON}"* ) ]]; then
    [[ -z "${FAKE_RUN_MARK:-}" ]] || : > "${FAKE_RUN_MARK}"
    command -p sleep "${FAKE_RUN_SLEEP}"
    [[ -z "${FAKE_RUN_DONE:-}" ]] || : > "${FAKE_RUN_DONE}"
fi
# the volumes and networks of a stack: FAKE_VOLUMES and FAKE_NETWORKS name the
# listing (own, foreign, unlabelled, mixed, fail), FAKE_VOLUMES_VIA and
# FAKE_NETWORKS_VIA the filter that shows it (label, name, both)
if [[ ( "$1" == volume || "$1" == network ) && "$2" == ls ]]; then
    kind="${1^^}"
    state_variable="FAKE_${kind}S"
    via_variable="FAKE_${kind}S_VIA"
    state="${!state_variable:-}"
    via="${!via_variable:-both}"
    filter=""
    for argument in "$@"; do
        case "${argument}" in
            label=*) filter=label ;;
            name=*) filter=name ;;
        esac
    done
    if [[ "${via}" == both || "${via}" == "${filter}" ]]; then
        case "${state}" in
            fail) exit 1 ;;
            own) echo "${COMPOSE_PROJECT_NAME}_x ${FAKE_OWNER}" ;;
            foreign) echo "${COMPOSE_PROJECT_NAME}_x ffffffff" ;;
            unlabelled) echo "${COMPOSE_PROJECT_NAME}_x " ;;
            mixed) echo "${COMPOSE_PROJECT_NAME}_x ${FAKE_OWNER}"; echo "${COMPOSE_PROJECT_NAME}_y " ;;
        esac
    fi
    exit 0
fi
# compose refuses a file whose ${VARIABLE:?message} is unset or empty
if [[ "$1" == compose ]]; then
    args=("$@")
    for ((i = 0; i < ${#args[@]}; i++)); do
        [[ "${args[i]}" == -f && -f "${args[i + 1]:-}" ]] || continue
        for name in $(grep -v '^[[:space:]]*#' "${args[i + 1]}" | grep -o '\${[A-Za-z0-9_]*:?' | tr -d '${:?'); do
            if [[ -z "${!name:-}" ]]; then
                echo "required variable ${name} is missing a value" >&2
                exit 1
            fi
        done
    done
fi
if [[ "$1" == ps ]]; then
    case "${FAKE_PS:-}" in
        fail) exit 1 ;;
        own) echo "c1 ${FAKE_OWNER}" ;;
        foreign) echo "c1 ffffffff" ;;
        unlabelled) echo "c1 " ;;
        own_then_unlabelled) echo "c1 ${FAKE_OWNER}"; echo "c2 " ;;
    esac
fi
if [[ "$1" == compose && " $* " == *" down "* ]]; then
    case "${FAKE_DOWN:-}" in
        fail) exit 1 ;;
        after_first)
            count=$(cat "${FAKE_STATE}/down" 2> /dev/null || echo 0)
            echo $((count + 1)) > "${FAKE_STATE}/down"
            [[ ${count} -eq 0 ]] || exit 1
            ;;
    esac
fi
# an image whose tag contains the text FAKE_RM_MATCH cannot be removed
if [[ "$1 $2" == "image rm" && -n "${FAKE_RM_MATCH:-}" && "$3" == *"${FAKE_RM_MATCH}"* ]]; then
    exit 1
fi
# the images of a stack: a listing prints an id for an image that exists
if [[ "$1 $2" == "image ls" ]]; then
    case "${FAKE_IMAGES:-present}" in
        fail) exit 1 ;;
        absent) ;;
        *) echo "0123456789ab" ;;
    esac
    exit 0
fi
if [[ "$1 $2" == "image rm" && "${FAKE_RM:-}" == fail ]]; then
    exit 1
fi
if [[ "$1" == build && "${FAKE_FIXTURE_BUILD:-}" == fail && " $* " == *"-unprivileged "* ]]; then
    exit 1
fi
# a container that is created or started prints its id; a name conflict, or
# anything but an id, is what a failed command prints
if [[ "$1" == create || ( "$1" == run && " $* " == *" -d "* ) ]]; then
    case "${FAKE_CREATE:-ok}" in
        conflict) echo "docker: Error response from daemon: Conflict. The container name is already in use" >&2; exit 125 ;;
        junk) echo "created" ;;
        *) printf '%064x\n' 1 ;;
    esac
    exit 0
fi
if [[ "$1" == run && -n "${FAKE_RUN_STATUS:-}" ]]; then
    echo "docker: run ended" >&2
    exit "${FAKE_RUN_STATUS}"
fi
if [[ "$1" == rm && "${FAKE_RM_CONTAINER:-}" == fail ]]; then
    echo "Error response from daemon: removal of container is already in progress" >&2
    exit 1
fi
# a network of the refused subnets overlaps another network
if [[ "$1 $2" == "network create" && " ${FAKE_REFUSE:-} " == *" $4 "* ]]; then
    exit 1
fi
# a network that is created prints its id
if [[ "$1 $2" == "network create" ]]; then
    printf '%064x\n' 2
    exit 0
fi
# the network of the stack is created with the container of the test runner;
# Docker refuses a subnet that overlaps one that exists
if [[ "$1" == compose && " $* " == *" up "* && " $* " == *" --no-start "* ]]; then
    if [[ "${FAKE_UP:-}" == error ]]; then
        echo "Error response from daemon: no such image"
        exit 1
    fi
    if [[ " ${FAKE_OVERLAP:-} " == *" ${E2E_SUBNET} "* ]] \
            || { [[ -n "${FAKE_NETSTATE:-}" ]] && grep -qx "${E2E_SUBNET}" "${FAKE_NETSTATE}" 2> /dev/null; }; then
        echo "Error response from daemon: Pool overlaps with other one on this address space"
        exit 1
    fi
    [[ -z "${FAKE_NETSTATE:-}" ]] || echo "${E2E_SUBNET}" >> "${FAKE_NETSTATE}"
fi
exit 0
FAKE
cat > "${WORK}/bin/sleep" << 'FAKE'
#!/usr/bin/env bash
exit 0
FAKE
chmod +x "${WORK}/bin/docker" "${WORK}/bin/sleep"
export PATH="${WORK}/bin:${PATH}"
export FAKE_DOCKER_LOG="${WORK}/docker.log"
export FAKE_STATE="${WORK}/state"
export FAKE_OWNER="${OWNER}"
export E2E_LOCK_DIR="${WORK}/locks"

# a command of the fake log that changes a stack, a network or an image
_changed() { grep -q -E '^(compose .* (down|up|run|build|rm|kill|start|restart|exec)|image rm|network (create|rm))' "${FAKE_DOCKER_LOG}"; }
# a command of the fake log that starts or builds something
_started() { grep -q -E '^(compose .* (up|run|build|rm|kill|start|restart|exec)|image rm|network (create|rm))' "${FAKE_DOCKER_LOG}"; }

# _runner <listing> <down> <runner> [argument ...]: runs a runner with the fake
# listing, and with a failing compose down when <down> is fail, or from the
# second down on when it is after_first
_runner() {
    local listing="$1" down="$2" runner="$3"
    shift 3
    : > "${FAKE_DOCKER_LOG}"
    rm -f "${FAKE_STATE}/down"
    OUTPUT=$(cd "${ROOT}" && env -u E2E_OWNER -u E2E_IMAGE -u E2E_CLIENT_IMAGE -u E2E_SUBNET -u E2E_TRANSFER -u CHECK_OWNER \
        FAKE_PS="${listing}" FAKE_DOWN="${down}" bash "${ROOT}/${runner}" "$@" 2>&1)
    STATUS=$?
}

# _helper <listing> <down> <script>: runs a script that sources tests/stack.sh
_helper() {
    : > "${FAKE_DOCKER_LOG}"
    rm -f "${FAKE_STATE}/down"
    OUTPUT=$(FAKE_PS="$1" FAKE_DOWN="$2" bash -c 'source "$1/tests/stack.sh"; stack_use "$2" x.yml; '"$3" _ "${ROOT}" "${STACK}" 2>&1)
    STATUS=$?
}

echo "==> Ownership contract: tests/stack.sh"

# the helper itself: the own stack and the images of the checkout are removed
# under the project of the checkout
_helper own "" stack_down
if [[ ${STATUS} -eq 0 ]] && grep -q "^compose -f x.yml down --volumes --remove-orphans \[project=${STACK}-${OWNER}\]" "${FAKE_DOCKER_LOG}" \
        && grep -q "^image rm ${PRODUCT}:e2e-${OWNER}" "${FAKE_DOCKER_LOG}" \
        && grep -q "^image rm ${PRODUCT}-defaults:e2e-${OWNER}" "${FAKE_DOCKER_LOG}"; then
    _pass "own_stack_is_removed_under_the_project_of_the_checkout"
else
    _fail "own_stack_is_removed_under_the_project_of_the_checkout" "${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# a stack without containers is removed when the listing succeeded
_helper empty "" stack_down
if [[ ${STATUS} -eq 0 ]] && grep -q "^compose -f x.yml down" "${FAKE_DOCKER_LOG}"; then
    _pass "stack_without_containers_is_removed_after_a_successful_listing"
else
    _fail "stack_without_containers_is_removed_after_a_successful_listing" "${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# a failed compose down is the result of the helper, and no image is removed
_helper own fail stack_down
if [[ ${STATUS} -ne 0 ]] && ! grep -q "^image rm" "${FAKE_DOCKER_LOG}"; then
    _pass "failed_compose_down_fails_the_cleanup"
else
    _fail "failed_compose_down_fails_the_cleanup" "${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# the EXIT trap of the runners: a green run with a failed final cleanup ends
# non-zero, a red run keeps its status, a green run with a clean cleanup ends zero
_helper own fail 'trap stack_exit EXIT; exit 0'
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"the cleanup of the stack ${STACK}-${OWNER} failed"* ]]; then
    _pass "green_run_with_a_failed_final_cleanup_exits_non_zero"
else
    _fail "green_run_with_a_failed_final_cleanup_exits_non_zero" "exit ${STATUS}: ${OUTPUT}"
fi
_helper own fail 'trap stack_exit EXIT; exit 3'
if [[ ${STATUS} -eq 3 ]]; then
    _pass "red_run_keeps_its_status_when_the_final_cleanup_fails"
else
    _fail "red_run_keeps_its_status_when_the_final_cleanup_fails" "exit ${STATUS}: ${OUTPUT}"
fi
_helper own "" 'trap stack_exit EXIT; exit 0'
if [[ ${STATUS} -eq 0 ]]; then
    _pass "green_run_with_a_clean_final_cleanup_exits_zero"
else
    _fail "green_run_with_a_clean_final_cleanup_exits_zero" "exit ${STATUS}: ${OUTPUT}"
fi

# the subnet pre-check: the first candidate when Docker accepts it, the next one
# when Docker refuses it, and none when Docker refuses every candidate
FIRST=$(bash -c 'source "$1/tests/stack.sh"; echo "${E2E_SUBNET} ${E2E_TRANSFER}"' _ "${ROOT}")
: > "${FAKE_DOCKER_LOG}"
CHOSEN=$(bash -c 'source "$1/tests/stack.sh"; stack_subnet && echo "${E2E_SUBNET} ${E2E_TRANSFER}"' _ "${ROOT}" 2>&1)
if [[ "${CHOSEN}" == "${FIRST}" ]]; then
    _pass "subnet_is_the_first_candidate_when_docker_accepts_it"
else
    _fail "subnet_is_the_first_candidate_when_docker_accepts_it" "first «${FIRST}», chosen «${CHOSEN}»"
fi
: > "${FAKE_DOCKER_LOG}"
CHOSEN=$(FAKE_REFUSE="${FIRST%% *}" bash -c 'source "$1/tests/stack.sh"; stack_subnet && echo "${E2E_SUBNET} ${E2E_TRANSFER}"' _ "${ROOT}" 2>&1)
if [[ -n "${CHOSEN}" && "${CHOSEN}" != "${FIRST}" && "${CHOSEN#*/24 }" == "${CHOSEN%.0/24 *}.10" ]]; then
    _pass "subnet_moves_to_the_next_candidate_when_docker_refuses_one"
else
    _fail "subnet_moves_to_the_next_candidate_when_docker_refuses_one" "first «${FIRST}», chosen «${CHOSEN}»"
fi
ALL=$(bash -c 'source "$1/tests/stack.sh"; for i in $(seq 0 63); do _subnet "$i"; printf "%s " "${E2E_SUBNET}"; done' _ "${ROOT}")
: > "${FAKE_DOCKER_LOG}"
if CHOSEN=$(FAKE_REFUSE="${ALL}" bash -c 'source "$1/tests/stack.sh"; stack_subnet' _ "${ROOT}" 2>&1); then
    _fail "no_subnet_when_docker_refuses_every_candidate" "chosen «${CHOSEN}»"
else
    _pass "no_subnet_when_docker_refuses_every_candidate"
fi

# the network of the stack: the subnet and the transfer address of the
# candidate that Docker accepted for the network, built into `configured`
_network() { # <script> — runs stack_network with the fake docker
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(bash -c 'source "$1/tests/stack.sh"; STACK_FILE=x.yml; export COMPOSE_PROJECT_NAME="$2"; '"$1" _ "${ROOT}" "${STACK}-${OWNER}" 2>&1)
    STATUS=$?
}
_network 'stack_network test-runner && echo "${E2E_SUBNET} ${E2E_TRANSFER}"'
if [[ ${STATUS} -eq 0 && "${OUTPUT##*$'\n'}" == "${FIRST}" && $(grep -c -- "--no-start" "${FAKE_DOCKER_LOG}") -eq 1 ]]; then
    _pass "network_is_created_with_the_first_candidate"
else
    _fail "network_is_created_with_the_first_candidate" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
# Docker refuses the first candidate when the network is created: the next
# candidate is built and tried, and its transfer address goes with it
FAKE_OVERLAP="${FIRST%% *}" _network 'stack_network && echo "${E2E_SUBNET} ${E2E_TRANSFER}"'
CHOSEN="${OUTPUT##*$'\n'}"
LAST_BUILD=$(grep -- " build --quiet" "${FAKE_DOCKER_LOG}" | tail -n 1)
if [[ ${STATUS} -eq 0 && "${CHOSEN}" != "${FIRST}" && "${CHOSEN#*/24 }" == "${CHOSEN%.0/24 *}.10" \
        && $(grep -c -- " build --quiet" "${FAKE_DOCKER_LOG}") -eq 2 \
        && "${LAST_BUILD}" == *"[subnet=${CHOSEN%% *} transfer=${CHOSEN#*/24 }]" ]]; then
    _pass "network_moves_to_the_next_candidate_and_builds_its_transfer_address_when_docker_refuses_the_network"
else
    _fail "network_moves_to_the_next_candidate_and_builds_its_transfer_address_when_docker_refuses_the_network" "exit ${STATUS}, first «${FIRST}», chosen «${CHOSEN}»: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
# another reason to refuse the network is no overlap: one attempt, then failure
FAKE_UP=error _network 'stack_network'
if [[ ${STATUS} -ne 0 && $(grep -c -- "--no-start" "${FAKE_DOCKER_LOG}") -eq 1 ]]; then
    _pass "network_fails_without_a_second_attempt_when_the_refusal_is_no_overlap"
else
    _fail "network_fails_without_a_second_attempt_when_the_refusal_is_no_overlap" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
# Docker refuses every candidate
FAKE_OVERLAP="${ALL}" _network 'stack_network'
if [[ ${STATUS} -ne 0 ]]; then
    _pass "network_fails_when_docker_refuses_every_candidate"
else
    _fail "network_fails_when_docker_refuses_every_candidate" "exit ${STATUS}: ${OUTPUT: -300}"
fi
# two owners compute the same candidate; the second one meets the network of
# the first and takes the next candidate, with its own transfer address
SAME_A=$(bash -c 'source "$1/tests/stack.sh"; E2E_OWNER=00110000; _subnet 0; echo "${E2E_SUBNET} ${E2E_TRANSFER}"' _ "${ROOT}")
SAME_B=$(bash -c 'source "$1/tests/stack.sh"; E2E_OWNER=40110000; _subnet 0; echo "${E2E_SUBNET} ${E2E_TRANSFER}"' _ "${ROOT}")
: > "${WORK}/networks"
FAKE_NETSTATE="${WORK}/networks" _network 'E2E_OWNER=00110000; _subnet 0; stack_network && echo "${E2E_SUBNET} ${E2E_TRANSFER}"'
CHOSEN_A="${OUTPUT##*$'\n'}"
STATUS_A=${STATUS}
FAKE_NETSTATE="${WORK}/networks" _network 'E2E_OWNER=40110000; _subnet 0; stack_network && echo "${E2E_SUBNET} ${E2E_TRANSFER}"'
CHOSEN_B="${OUTPUT##*$'\n'}"
if [[ "${SAME_A}" == "${SAME_B}" && "${SAME_A}" == "10.128.17.0/24 10.128.17.10" && ${STATUS_A} -eq 0 && ${STATUS} -eq 0 \
        && "${CHOSEN_A}" == "${SAME_A}" && "${CHOSEN_B}" != "${CHOSEN_A}" \
        && "${CHOSEN_B#*/24 }" == "${CHOSEN_B%.0/24 *}.10" ]]; then
    _pass "two_owners_with_the_same_candidate_get_different_networks_and_transfer_addresses"
else
    _fail "two_owners_with_the_same_candidate_get_different_networks_and_transfer_addresses" "a «${SAME_A}» b «${SAME_B}», chosen a «${CHOSEN_A}» (${STATUS_A}) b «${CHOSEN_B}» (${STATUS}): ${OUTPUT}"
fi

# the fake docker refuses a compose file whose required variable is absent, as
# compose does, so the cases below can show that the runners define them
: > "${FAKE_DOCKER_LOG}"
OUTPUT=$(cd "${ROOT}" && env -u E2E_OWNER -u E2E_SUBNET -u E2E_TRANSFER docker compose -f tests/e2e/docker-compose.yml down 2>&1)
if [[ $? -ne 0 && "${OUTPUT}" == *"required variable"* ]]; then
    _pass "fake_docker_refuses_a_compose_file_with_an_absent_required_variable"
else
    _fail "fake_docker_refuses_a_compose_file_with_an_absent_required_variable" "${OUTPUT}"
fi

# a run starts with none of the variables the compose file requires in its
# environment: the first compose call, the removal of an old stack, has them
for runner in "tests/run-e2e.sh" "test.sh localhost"; do
    name="${runner%% *}"
    name="${name##*/}"
    # shellcheck disable=SC2086
    _runner empty "" ${runner}
    if grep -q "^compose -f tests/e2e/docker-compose.yml down" "${FAKE_DOCKER_LOG}" && [[ "${OUTPUT}" != *"required variable"* ]]; then
        _pass "${name%.sh}_defines_the_required_variables_before_the_first_compose_call"
    else
        _fail "${name%.sh}_defines_the_required_variables_before_the_first_compose_call" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
    fi
done

# the images of the checkout are removed after the stack: a failed removal, or a
# failed listing, turns a green run red, a red run keeps its status, and an
# image that is absent is no error
FAKE_RM=fail _helper own "" 'trap stack_exit EXIT; exit 0'
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"the cleanup of the stack ${STACK}-${OWNER} failed"* ]]; then
    _pass "green_run_with_a_failed_image_removal_exits_non_zero"
else
    _fail "green_run_with_a_failed_image_removal_exits_non_zero" "exit ${STATUS}: ${OUTPUT}"
fi
FAKE_RM=fail _helper own "" 'trap stack_exit EXIT; exit 3'
if [[ ${STATUS} -eq 3 ]]; then
    _pass "red_run_keeps_its_status_when_the_image_removal_fails"
else
    _fail "red_run_keeps_its_status_when_the_image_removal_fails" "exit ${STATUS}: ${OUTPUT}"
fi
FAKE_IMAGES=fail _helper own "" 'trap stack_exit EXIT; exit 0'
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be looked up"* ]] && ! grep -q "^image rm" "${FAKE_DOCKER_LOG}"; then
    _pass "green_run_with_a_failed_image_listing_exits_non_zero_and_removes_nothing"
else
    _fail "green_run_with_a_failed_image_listing_exits_non_zero_and_removes_nothing" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
FAKE_IMAGES=absent _helper own "" 'trap stack_exit EXIT; exit 0'
if [[ ${STATUS} -eq 0 ]] && ! grep -q "^image rm" "${FAKE_DOCKER_LOG}"; then
    _pass "green_run_with_an_absent_image_exits_zero"
else
    _fail "green_run_with_an_absent_image_exits_zero" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
# a stack that could not be removed keeps its images
_helper own fail stack_down
if [[ ${STATUS} -ne 0 ]] && ! grep -q "^image " "${FAKE_DOCKER_LOG}"; then
    _pass "failed_stack_removal_keeps_the_images"
else
    _fail "failed_stack_removal_keeps_the_images" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# a stack without containers keeps everything when a volume or a network of its
# project is of another owner or of none, also at the end of a list, or cannot
# be listed, whether the project label or the name prefix shows it; volumes and
# networks that all carry this owner are removed with the stack
for kind in VOLUMES NETWORKS; do
    for via in label name; do
        for state in foreign unlabelled mixed fail; do
            export "FAKE_${kind}=${state}" "FAKE_${kind}_VIA=${via}"
            _helper empty "" stack_down
            unset "FAKE_${kind}" "FAKE_${kind}_VIA"
            if [[ ${STATUS} -ne 0 ]] && ! grep -q ' down ' "${FAKE_DOCKER_LOG}" && ! grep -q '^image rm' "${FAKE_DOCKER_LOG}" \
                    && [[ "${OUTPUT}" == *"another owner, or of none"* || "${OUTPUT}" == *"could not be listed"* ]]; then
                _pass "stack_without_containers_keeps_everything_when_a_${kind,,}_listing_by_${via}_is_${state}"
            else
                _fail "stack_without_containers_keeps_everything_when_a_${kind,,}_listing_by_${via}_is_${state}" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
            fi
        done
    done
done
export FAKE_VOLUMES=own FAKE_NETWORKS=own
_helper empty "" stack_down
unset FAKE_VOLUMES FAKE_NETWORKS
if [[ ${STATUS} -eq 0 ]] && grep -q ' down ' "${FAKE_DOCKER_LOG}" && grep -q '^volume ls .*label=com.docker.compose.project=' "${FAKE_DOCKER_LOG}" \
        && grep -q '^network ls .*name=' "${FAKE_DOCKER_LOG}"; then
    _pass "stack_with_volumes_and_networks_of_this_owner_is_removed"
else
    _fail "stack_with_volumes_and_networks_of_this_owner_is_removed" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# every runner keeps a stack it cannot list, one with a container of another
# owner, one with an unlabelled container, and one whose last container has no label
for runner in "tests/run-e2e.sh" "test.sh localhost"; do
    name="${runner%% *}"
    name="${name##*/}"
    for listing in fail foreign unlabelled own_then_unlabelled; do
        # shellcheck disable=SC2086
        _runner "${listing}" "" ${runner}
        if [[ ${STATUS} -ne 0 ]] && ! _changed && [[ "${OUTPUT}" == *"could not be listed"* || "${OUTPUT}" == *"another owner, or of none"* ]]; then
            _pass "${name%.sh}_keeps_the_stack_on_a_${listing}_listing"
        else
            _fail "${name%.sh}_keeps_the_stack_on_a_${listing}_listing" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
        fi
    done
    # the cleanup at the start fails: the runner starts nothing
    # shellcheck disable=SC2086
    _runner own fail ${runner}
    if [[ ${STATUS} -ne 0 ]] && ! _started; then
        _pass "${name%.sh}_starts_nothing_after_a_failed_cleanup"
    else
        _fail "${name%.sh}_starts_nothing_after_a_failed_cleanup" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
    fi
    # the cleanup at the start works and the final cleanup of the run fails: the
    # runner ends non-zero and reports the cleanup
    # shellcheck disable=SC2086
    _runner own after_first ${runner}
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"the cleanup of the stack ${STACK}-${OWNER} failed"* ]]; then
        _pass "${name%.sh}_reports_a_failed_final_cleanup"
    else
        _fail "${name%.sh}_reports_a_failed_final_cleanup" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
    fi
done

# the lock of the stack is held: no runner of that stack touches it
mkdir -p "${E2E_LOCK_DIR}"
exec 8> "${E2E_LOCK_DIR}/e2e-${STACK}.lock"
flock -n 8
for runner in "tests/run-e2e.sh" "test.sh localhost"; do
    name="${runner%% *}"
    name="${name##*/}"
    # shellcheck disable=SC2086
    _runner own "" ${runner}
    if [[ ${STATUS} -ne 0 ]] && ! _changed && [[ "${OUTPUT}" == *"another command of the stack ${STACK}"* ]]; then
        _pass "${name%.sh}_changes_nothing_while_the_lock_is_held"
    else
        _fail "${name%.sh}_changes_nothing_while_the_lock_is_held" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
    fi
done
exec 8>&-

echo "==> Ownership contract: the contract scripts of tests/"

# _script <script> [argument ...]: runs a real contract script against the fake
# docker, with the failures that the caller sets in the environment
_script() {
    : > "${FAKE_DOCKER_LOG}"
    mkdir -p "${WORK}/img"
    rm -f "${WORK}/img/check" "${WORK}/img/ls-count"
    OUTPUT=$(cd "${ROOT}" && FAKE_IMAGE_STATE="${WORK}/img" PRIVATE_LOCK_WAIT=1 bash "${ROOT}/tests/$1" "${@:2}" 2>&1)
    STATUS=$?
}
_removed_nothing() { ! grep -q '^rm ' "${FAKE_DOCKER_LOG}"; }

# the status of a probe: only 127, program not found, shows absence; 126 can be
# a file that exists but is not executable, 125 a failure of docker itself, and
# 0 a program that runs
for status in 127 126 125 0; do
    FAKE_RUN_STATUS="${status}" _script image-contract.sh "${PRODUCT}"
    if [[ "${status}" == 127 ]]; then
        if [[ "${OUTPUT}" == *"PASS  ${PRODUCT}_no_sh"* ]]; then
            _pass "probe_with_status_${status}_shows_absence"
        else
            _fail "probe_with_status_${status}_shows_absence" "exit ${STATUS}: ${OUTPUT: -400}"
        fi
    else
        if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  ${PRODUCT}_no_sh"* && "${OUTPUT}" != *"PASS  ${PRODUCT}_no_sh"* ]]; then
            _pass "probe_with_status_${status}_shows_no_absence"
        else
            _fail "probe_with_status_${status}_shows_no_absence" "exit ${STATUS}: ${OUTPUT: -400}"
        fi
    fi
done

# a create that fails (name conflict) or prints no id removes nothing and is a failure
for script in image-contract.sh config-contract.sh; do
    for create in conflict junk; do
        FAKE_CREATE="${create}" _script "${script}" "${PRODUCT}"
        if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"did not create a container"* ]] && _removed_nothing; then
            _pass "${script%.sh}_removes_nothing_after_a_${create}_create"
        else
            _fail "${script%.sh}_removes_nothing_after_a_${create}_create" "exit ${STATUS}: ${OUTPUT: -400}; $(cat "${FAKE_DOCKER_LOG}")"
        fi
    done
    # a container that cannot be removed is a failure
    FAKE_RM_CONTAINER=fail _script "${script}" "${PRODUCT}"
    if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be removed"* && "${OUTPUT}" == *"FAIL  container_commands"* ]]; then
        _pass "${script%.sh}_fails_when_a_container_cannot_be_removed"
    else
        _fail "${script%.sh}_fails_when_a_container_cannot_be_removed" "exit ${STATUS}: ${OUTPUT: -400}"
    fi
done

# the generator image of the config contract: a failed listing or a failed
# removal is a failure, an absent image is none
FAKE_IMAGES=fail _script config-contract.sh "${PRODUCT}"
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  the image "*"-config-contract could not be looked up"* ]]; then
    _pass "config_contract_fails_when_the_generator_image_cannot_be_looked_up"
else
    _fail "config_contract_fails_when_the_generator_image_cannot_be_looked_up" "exit ${STATUS}: ${OUTPUT: -400}"
fi
FAKE_RM=fail _script config-contract.sh "${PRODUCT}"
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  the image "*"could not be removed"* ]]; then
    _pass "config_contract_fails_when_the_generator_image_cannot_be_removed"
else
    _fail "config_contract_fails_when_the_generator_image_cannot_be_removed" "exit ${STATUS}: ${OUTPUT: -400}"
fi
FAKE_IMAGES=absent _script config-contract.sh "${PRODUCT}"
if [[ "${OUTPUT}" != *"FAIL  the image "* ]]; then
    _pass "config_contract_takes_an_absent_generator_image_for_removed"
else
    _fail "config_contract_takes_an_absent_generator_image_for_removed" "exit ${STATUS}: ${OUTPUT: -400}"
fi

# the probe network of the subnet pre-check: a network that already exists under
# a name like it is foreign and stays; only the id of the network that this call
# created is removed
: > "${FAKE_DOCKER_LOG}"
bash -c 'source "$1/tests/stack.sh"; stack_subnet' _ "${ROOT}" > /dev/null 2>&1
STATUS=$?
if [[ ${STATUS} -eq 0 ]] && grep -q -E '^network rm [0-9a-f]{64}( |$)' "${FAKE_DOCKER_LOG}" \
        && ! grep -E '^network rm ' "${FAKE_DOCKER_LOG}" | grep -q -v -E '^network rm [0-9a-f]{64}( |$)' \
        && ! grep -q "^network rm bind-e2e-probe" "${FAKE_DOCKER_LOG}"; then
    _pass "foreign_network_named_like_the_probe_is_not_removed"
else
    _fail "foreign_network_named_like_the_probe_is_not_removed" "exit ${STATUS}: $(cat "${FAKE_DOCKER_LOG}")"
fi
# the generator of the config contract runs from the unprivileged fixture, and
# the build stage image itself never runs; its files are read from a container
# that does not run
_script config-contract.sh "${PRODUCT}"
BUILDER="${PRODUCT}:check-${OWNER}-config-contract"
if grep -q "^build --quiet --build-arg BUILDER=${BUILDER} --tag ${BUILDER}-unprivileged tests/generator" "${FAKE_DOCKER_LOG}" \
        && grep -q -E "^run --rm .*--entrypoint sh ${BUILDER}-unprivileged " "${FAKE_DOCKER_LOG}" \
        && ! grep -q -E "^run .* ${BUILDER}( |\$)" "${FAKE_DOCKER_LOG}" \
        && grep -q "^cp [0-9a-f]\{64\}:/root/etc/bind/named.conf -" "${FAKE_DOCKER_LOG}"; then
    _pass "config_contract_runs_the_generator_from_the_unprivileged_fixture_and_never_runs_the_build_stage"
else
    _fail "config_contract_runs_the_generator_from_the_unprivileged_fixture_and_never_runs_the_build_stage" "$(grep -E '^(run|build|cp|create) ' "${FAKE_DOCKER_LOG}")"
fi
FAKE_FIXTURE_BUILD=fail _script config-contract.sh "${PRODUCT}"
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  builds_the_unprivileged_generator_fixture"* ]]; then
    _pass "config_contract_fails_when_the_generator_fixture_does_not_build"
else
    _fail "config_contract_fails_when_the_generator_fixture_does_not_build" "exit ${STATUS}: ${OUTPUT: -400}"
fi

# the helper images that the compose file builds, the mounted configuration
# and the test runner, are removed with the stack under their tags of this
# checkout, and only these tags
_helper own "" 'trap stack_exit EXIT; exit 0'
if [[ ${STATUS} -eq 0 ]] && grep -q "^image rm bind-e2e-mounted-config:${OWNER} " "${FAKE_DOCKER_LOG}" \
        && grep -q "^image rm bind-e2e-test-runner:${OWNER} " "${FAKE_DOCKER_LOG}" \
        && ! grep -E '^image (rm|prune)' "${FAKE_DOCKER_LOG}" | grep -q -v -E "(:e2e-${OWNER}|:${OWNER})( |\\$)"; then
    _pass "helper_images_of_the_checkout_are_removed_after_a_green_run"
else
    _fail "helper_images_of_the_checkout_are_removed_after_a_green_run" "exit ${STATUS}: ${OUTPUT}; $(grep '^image' "${FAKE_DOCKER_LOG}")"
fi
FAKE_RM_MATCH="bind-e2e-test-runner:${OWNER}" _helper own "" 'trap stack_exit EXIT; exit 0'
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"the cleanup of the stack ${STACK}-${OWNER} failed"* ]]; then
    _pass "failed_removal_of_a_helper_image_turns_a_green_run_red"
else
    _fail "failed_removal_of_a_helper_image_turns_a_green_run_red" "exit ${STATUS}: ${OUTPUT}"
fi
# a stack that could not be removed keeps its helper images as well
_helper own fail 'trap stack_exit EXIT; exit 0'
if [[ ${STATUS} -ne 0 ]] && ! grep -q "^image rm" "${FAKE_DOCKER_LOG}"; then
    _pass "failed_stack_removal_keeps_the_helper_images"
else
    _fail "failed_stack_removal_keeps_the_helper_images" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
# the stopped container of the config contract carries the owner and the queue label
_script config-contract.sh "${PRODUCT}"
if grep -q -E "^create --label claude.machine-run=[^ ]* --label bind.e2e-owner=${OWNER} --label bind.e2e-run=[^ ]+ ${PRODUCT}:check-${OWNER}-config-contract( |\\$)" "${FAKE_DOCKER_LOG}"; then
    _pass "stopped_generator_container_carries_the_queue_and_the_owner_label"
else
    _fail "stopped_generator_container_carries_the_queue_and_the_owner_label" "$(grep '^create' "${FAKE_DOCKER_LOG}")"
fi

# the default place of the locks is the ignored build/ of the checkout, as
# `e2e-<stack>.lock` and `check-image.lock`; a copy of the helpers shows it
# without leaving a file in the checkout
mkdir -p "${WORK}/checkout/tests"
cp "${ROOT}/tests/stack.sh" "${ROOT}/tests/private-image.sh" "${WORK}/checkout/tests/"
LOCK=$(env -u E2E_LOCK_DIR bash -c 'source "$1/tests/stack.sh"; stack_use "$2" x.yml; echo "${STACK_LOCK}"' _ "${WORK}/checkout" "${STACK}")
if [[ "${LOCK}" == "${WORK}/checkout/build/e2e-${STACK}.lock" && -f "${LOCK}" ]]; then
    _pass "stack_lock_lives_in_the_build_directory_of_the_checkout"
else
    _fail "stack_lock_lives_in_the_build_directory_of_the_checkout" "«${LOCK}»"
fi
LOCK=$(env -u E2E_LOCK_DIR bash -c 'source "$1/tests/private-image.sh"; private_lock; echo "${PRIVATE_LOCK}"' _ "${WORK}/checkout")
if [[ "${LOCK}" == "${WORK}/checkout/build/check-image.lock" && -f "${LOCK}" ]]; then
    _pass "check_image_lock_lives_in_the_build_directory_of_the_checkout"
else
    _fail "check_image_lock_lives_in_the_build_directory_of_the_checkout" "«${LOCK}»"
fi

echo "==> Ownership contract: tests/private-image.sh"

# _private <remove>: runs a script that sources tests/private-image.sh
_private() {
    : > "${FAKE_DOCKER_LOG}"
    mkdir -p "${WORK}/img"
    if [[ -n "${PRIOR:-}" ]]; then
        printf '%s\n' "${PRIOR}" > "${WORK}/img/check"
    else
        rm -f "${WORK}/img/check" "${WORK}/img/ls-count"
    fi
    OUTPUT=$(FAKE_IMAGE_STATE="${WORK}/img" FAKE_RM="$1" PRIVATE_LOCK_WAIT=1 bash -c 'source "$1/tests/private-image.sh"; trap private_exit EXIT; '"$2" _ "${ROOT}" "${PRODUCT}" 2>&1)
    STATUS=$?
}

# the image is built under the tag of the checkout with the override file, and
# removed again
_private "" 'private_image "$2" || exit 1; echo "${TESTED}"; exit 0'
if [[ ${STATUS} -eq 0 && "${OUTPUT}" == *"${PRODUCT}:check-${OWNER}" ]] \
        && grep -q "^compose -f ${ROOT}/docker-compose.y.*ml -f ${ROOT}/tests/check-image.yml build --quiet" "${FAKE_DOCKER_LOG}" \
        && grep -q "^image rm ${PRODUCT}:check-${OWNER}" "${FAKE_DOCKER_LOG}"; then
    _pass "image_for_the_checks_is_built_under_the_tag_of_the_checkout_and_removed"
else
    _fail "image_for_the_checks_is_built_under_the_tag_of_the_checkout_and_removed" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# a failed removal turns a green script red, and a red script keeps its status
_private fail 'private_image "$2" || exit 1; exit 0'
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be removed"* ]]; then
    _pass "failed_removal_of_the_check_image_fails_a_green_script"
else
    _fail "failed_removal_of_the_check_image_fails_a_green_script" "exit ${STATUS}: ${OUTPUT}"
fi
_private fail 'private_image "$2" || exit 1; exit 3'
if [[ ${STATUS} -eq 3 ]]; then
    _pass "failed_removal_of_the_check_image_keeps_the_status_of_a_red_script"
else
    _fail "failed_removal_of_the_check_image_keeps_the_status_of_a_red_script" "exit ${STATUS}: ${OUTPUT}"
fi

# the lock of the check images is held by another script of the checkout: the
# script neither builds nor reads nor removes
mkdir -p "${E2E_LOCK_DIR}"
exec 8> "${E2E_LOCK_DIR}/check-image.lock"
flock -n 8
_private "" 'private_image "$2" || exit 1; exit 0'
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"holds the lock"* ]] && ! _changed; then
    _pass "check_image_is_not_built_while_another_script_holds_the_lock"
else
    _fail "check_image_is_not_built_while_another_script_holds_the_lock" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
exec 8>&-

echo "==> Ownership contract: the cleanup of the check image and of the containers of a run"

# _wrapped <seconds> <script> [argument ...]: the real contract script under
# `timeout` with TERM after <seconds> to the script alone (--foreground), so the
# signal arrives while a child still runs; the status of the script is kept
_wrapped() {
    local seconds="$1"
    shift
    : > "${FAKE_DOCKER_LOG}"
    mkdir -p "${WORK}/img"
    rm -f "${WORK}/img/check" "${WORK}/img/ls-count" "${WORK}/img/early" "${WORK}/img/building"
    WRAPPED_COUNT=$((${WRAPPED_COUNT:-0} + 1))
    mkdir -p "${WORK}/locks-wrapped-${WRAPPED_COUNT}"
    OUTPUT=$(cd "${ROOT}" && E2E_LOCK_DIR="${WORK}/locks-wrapped-${WRAPPED_COUNT}" FAKE_IMAGE_STATE="${WORK}/img" PRIVATE_LOCK_WAIT=1 timeout --foreground --preserve-status -s "${SIG:-TERM}" "${seconds}" bash "${ROOT}/tests/$1" "${@:2}" 2>&1)
    STATUS=$?
}
SWEPT=$(printf '%064x' 7)
TAG="${PRODUCT}:check-${OWNER}"

# a signal during the build: the tag that the build created is removed, the status is that of TERM
FAKE_BUILD_SLEEP=3 _wrapped 1 image-contract.sh "${PRODUCT}"
if [[ ${STATUS} -eq 143 && ! -f "${WORK}/img/check" && ! -f "${WORK}/img/early" ]] && grep -q "^image rm ${TAG}" "${FAKE_DOCKER_LOG}"; then
    _pass "a_signal_during_the_build_removes_the_private_image_and_keeps_the_status"
else
    _fail "a_signal_during_the_build_removes_the_private_image_and_keeps_the_status" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# a signal during the contract, while a container command runs: the containers of
# the run that are left are found by the label of the run and removed by their ids,
# the private image is removed, and the status is that of TERM
rm -f "${WORK}/term-run" "${WORK}/term-run-done" "${WORK}/term-run-done.early"
FAKE_RUN_SLEEP=3 FAKE_RUN_SLEEP_ON=--entrypoint FAKE_RUN_MARK="${WORK}/term-run" FAKE_RUN_DONE="${WORK}/term-run-done" FAKE_SWEEP="${SWEPT}" _wrapped 1 image-contract.sh "${PRODUCT}"
RUN_LABEL=$(grep -o -m 1 -E -e "--filter label=${REPO}.e2e-run=[^ ]+" "${FAKE_DOCKER_LOG}")
if [[ ${STATUS} -eq 143 && -f "${WORK}/term-run" && ! -f "${WORK}/term-run-done.early" && ! -f "${WORK}/img/check" && -n "${RUN_LABEL}" ]] \
        && grep -q "^ps -a --quiet --no-trunc ${RUN_LABEL}" "${FAKE_DOCKER_LOG}" \
        && grep -q "^rm -fv ${SWEPT}" "${FAKE_DOCKER_LOG}" && grep -q "^image rm ${TAG}" "${FAKE_DOCKER_LOG}"; then
    _pass "a_signal_during_the_contract_removes_the_containers_of_the_run_by_label_and_id_and_the_image"
else
    _fail "a_signal_during_the_contract_removes_the_containers_of_the_run_by_label_and_id_and_the_image" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# every transient container carries the owner, the machine and the run label, and
# the sweep asks for exactly the label of the run
_wrapped 30 image-contract.sh "${PRODUCT}"
RUN_LABEL=$(grep -o -m 1 -E -e "--filter label=${REPO}.e2e-run=[^ ]+" "${FAKE_DOCKER_LOG}")
RUN_VALUE="${RUN_LABEL#--filter label=}"
UNLABELLED=$(grep -E '^(run|create) ' "${FAKE_DOCKER_LOG}" | grep -c -v -E -e "--label claude.machine-run=[^ ]* --label ${REPO}.e2e-owner=${OWNER} --label ${RUN_VALUE//./\\.}( |\$)")
if [[ -n "${RUN_VALUE}" && ${UNLABELLED} -eq 0 ]] && grep -q -E '^(run|create) ' "${FAKE_DOCKER_LOG}"; then
    _pass "every_transient_container_carries_the_owner_the_machine_and_the_run_label"
else
    _fail "every_transient_container_carries_the_owner_the_machine_and_the_run_label" "run label «${RUN_VALUE}», ${UNLABELLED} containers without it: $(grep -E '^(run|create) ' "${FAKE_DOCKER_LOG}")"
fi

# a failed build that created the tag is cleaned up like any other
FAKE_BUILD_FAIL=fail _wrapped 30 image-contract.sh "${PRODUCT}"
if [[ ${STATUS} -ne 0 && ! -f "${WORK}/img/check" ]] && grep -q "^image rm ${TAG}" "${FAKE_DOCKER_LOG}"; then
    _pass "a_failed_build_that_created_the_tag_removes_it"
else
    _fail "a_failed_build_that_created_the_tag_removes_it" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# a lookup that fails at the cleanup fails a green script, keeps the status of a
# red one, and removes nothing it could not look up
FAKE_CHECK_LS=after_first _private "" 'private_image "$2" || exit 1; exit 0'
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"could not be looked up"* ]] && ! grep -q "^image rm" "${FAKE_DOCKER_LOG}"; then
    _pass "a_failed_lookup_at_the_cleanup_fails_a_green_script_and_removes_nothing"
else
    _fail "a_failed_lookup_at_the_cleanup_fails_a_green_script_and_removes_nothing" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
FAKE_CHECK_LS=after_first _private "" 'private_image "$2" || exit 1; exit 3'
if [[ ${STATUS} -eq 3 ]]; then
    _pass "a_failed_lookup_at_the_cleanup_keeps_the_status_of_a_red_script"
else
    _fail "a_failed_lookup_at_the_cleanup_keeps_the_status_of_a_red_script" "exit ${STATUS}: ${OUTPUT}"
fi
# a lookup that fails before the build stops the script before it builds
FAKE_CHECK_LS=fail _private "" 'private_image "$2" || exit 1; exit 0'
if [[ ${STATUS} -ne 0 ]] && ! grep -q " build " "${FAKE_DOCKER_LOG}"; then
    _pass "a_failed_lookup_before_the_build_builds_nothing"
else
    _fail "a_failed_lookup_before_the_build_builds_nothing" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
# a tag that existed before with the same image id stays; one that the build changed is removed
PRIOR=img1 FAKE_BUILD_ID=img1 _private "" 'private_image "$2" || exit 1; exit 0'
if [[ ${STATUS} -eq 0 ]] && ! grep -q "^image rm" "${FAKE_DOCKER_LOG}" && [[ -f "${WORK}/img/check" ]]; then
    _pass "a_tag_that_existed_before_with_the_same_id_stays"
else
    _fail "a_tag_that_existed_before_with_the_same_id_stays" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
PRIOR=img1 FAKE_BUILD_ID=img2 _private "" 'private_image "$2" || exit 1; exit 0'
if [[ ${STATUS} -eq 0 ]] && grep -q "^image rm ${TAG}" "${FAKE_DOCKER_LOG}" && [[ ! -f "${WORK}/img/check" ]]; then
    _pass "a_tag_that_the_build_changed_is_removed"
else
    _fail "a_tag_that_the_build_changed_is_removed" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
# a sweep that cannot list the containers of the run, or whose removal fails, fails a green script
FAKE_SWEEP=fail _private "" 'private_image "$2" || exit 1; exit 0'
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"containers of this run could not be looked up"* ]]; then
    _pass "a_sweep_that_cannot_list_the_containers_fails_a_green_script"
else
    _fail "a_sweep_that_cannot_list_the_containers_fails_a_green_script" "exit ${STATUS}: ${OUTPUT}"
fi
FAKE_SWEEP="${SWEPT}" FAKE_RM_CONTAINER=fail _private "" 'private_image "$2" || exit 1; exit 0'
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"of this run could not be removed"* ]]; then
    _pass "a_sweep_whose_removal_fails_fails_a_green_script"
else
    _fail "a_sweep_whose_removal_fails_fails_a_green_script" "exit ${STATUS}: ${OUTPUT}"
fi


# a second signal during the cleanup does not end it: the removal that runs
# completes, the lock stays held while the cleanup runs, also after the second
# signal, the removal of the image still follows, the lock is free afterwards,
# and the status of the first signal is kept. the inner timeout delivers the
# first signal to the command alone after 1 s, while a container command runs, and the
# outer timeout, which owns the process group, delivers the second to the group after
# 3.5 s, while a removal runs.
rm -f "${WORK}/rm-started" "${WORK}/rm-done" "${WORK}/second-run" "${WORK}/second-run-done" "${WORK}/second-run-done.early"
: > "${FAKE_DOCKER_LOG}"
mkdir -p "${WORK}/img"
rm -f "${WORK}/img/check" "${WORK}/img/ls-count"
(
    cd "${ROOT}" && FAKE_IMAGE_STATE="${WORK}/img" PRIVATE_LOCK_WAIT=1 FAKE_RUN_SLEEP=2 FAKE_RUN_SLEEP_ON=--entrypoint FAKE_RUN_MARK="${WORK}/second-run" FAKE_RUN_DONE="${WORK}/second-run-done" FAKE_SWEEP="${SWEPT}" \
        FAKE_RM_SLEEP=3 FAKE_RM_SLEEP_ON="${SWEPT}" FAKE_RM_MARK="${WORK}/rm-started" FAKE_RM_DONE="${WORK}/rm-done" \
        timeout --preserve-status --signal=TERM 3.5 timeout --foreground --preserve-status --signal=TERM 1 bash "${ROOT}/tests/image-contract.sh" "${PRODUCT}" > "${WORK}/second.out" 2>&1
) &
JOB=$!
for _ in $(seq 150); do
    [[ -f "${WORK}/rm-started" ]] && break
    command -p sleep 0.1
done
LOCK="${E2E_LOCK_DIR}/check-image.lock"
HELD_BEFORE=0
( flock -n 8 ) 8> "${LOCK}" || HELD_BEFORE=1
command -p sleep 2
HELD_AFTER_SECOND=0
( flock -n 8 ) 8> "${LOCK}" || HELD_AFTER_SECOND=1
wait "${JOB}"
STATUS=$?
FREE=0
( flock -n 8 ) 8> "${LOCK}" && FREE=1
if [[ ${STATUS} -eq 143 && ${HELD_BEFORE} -eq 1 && ${HELD_AFTER_SECOND} -eq 1 && ${FREE} -eq 1 && -f "${WORK}/rm-done" && -f "${WORK}/second-run" && ! -f "${WORK}/second-run-done.early" && ! -f "${WORK}/img/check" ]] \
        && grep -q "^image rm ${TAG}" "${FAKE_DOCKER_LOG}"; then
    _pass "a_second_signal_during_the_cleanup_does_not_end_it_and_keeps_the_lock_and_the_status"
else
    _fail "a_second_signal_during_the_cleanup_does_not_end_it_and_keeps_the_lock_and_the_status" "exit ${STATUS}, lock held before ${HELD_BEFORE} after the second signal ${HELD_AFTER_SECOND}, free ${FREE}, removal done $([[ -f "${WORK}/rm-done" ]] && echo yes || echo no), image $([[ -f "${WORK}/img/check" ]] && echo left || echo removed): $(tail -n 5 "${WORK}/second.out"); $(grep -E '^(rm|image rm)' "${FAKE_DOCKER_LOG}")"
fi

# the helper images of the config contract, the generator image and the fixture,
# are removed by the cleanup of the script, the fixture first, also after an
# interruption after the helper build; a failed partial build and a normal run
# leave nothing behind either
HELPER="${PRODUCT}:check-${OWNER}-config-contract"
rm -f "${WORK}/helper-run" "${WORK}/helper-run-done" "${WORK}/helper-run-done.early"
FAKE_HELPER_STATE=1 FAKE_RUN_SLEEP=8 FAKE_RUN_SLEEP_ON=-config-contract FAKE_RUN_MARK="${WORK}/helper-run" FAKE_RUN_DONE="${WORK}/helper-run-done" _wrapped 4 config-contract.sh "${PRODUCT}"
if [[ ${STATUS} -eq 143 && -f "${WORK}/helper-run" && ! -f "${WORK}/helper-run-done.early" && ! -f "${WORK}/img/helper-check-${OWNER}-config-contract" ]] \
        && grep -q "^image rm ${HELPER} " "${FAKE_DOCKER_LOG}"; then
    _pass "an_interruption_after_the_generator_build_removes_the_generator_image"
else
    _fail "an_interruption_after_the_generator_build_removes_the_generator_image" "exit ${STATUS}, a container command started $([[ -f "${WORK}/helper-run" ]] && echo yes || echo no): ${OUTPUT: -300}; $(grep -E '^(build|image)' "${FAKE_DOCKER_LOG}")"
fi
rm -f "${WORK}/helper-run" "${WORK}/helper-run-done" "${WORK}/helper-run-done.early"
FAKE_HELPER_STATE=1 FAKE_RUN_SLEEP=8 FAKE_RUN_SLEEP_ON=-config-contract-unprivileged FAKE_RUN_MARK="${WORK}/helper-run" FAKE_RUN_DONE="${WORK}/helper-run-done" _wrapped 4 config-contract.sh "${PRODUCT}"
FIXTURE_LINE=$(grep -n "^image rm ${HELPER}-unprivileged " "${FAKE_DOCKER_LOG}" | head -n 1 | cut -d: -f1)
GENERATOR_LINE=$(grep -n "^image rm ${HELPER} " "${FAKE_DOCKER_LOG}" | head -n 1 | cut -d: -f1)
if [[ ${STATUS} -eq 143 && -f "${WORK}/helper-run" && ! -f "${WORK}/helper-run-done.early" && -n "${FIXTURE_LINE}" && -n "${GENERATOR_LINE}" && ${FIXTURE_LINE} -lt ${GENERATOR_LINE} ]] \
        && [[ ! -f "${WORK}/img/helper-check-${OWNER}-config-contract" && ! -f "${WORK}/img/helper-check-${OWNER}-config-contract-unprivileged" ]]; then
    _pass "an_interruption_after_the_fixture_build_removes_the_fixture_before_the_generator_image"
else
    _fail "an_interruption_after_the_fixture_build_removes_the_fixture_before_the_generator_image" "exit ${STATUS}, fixture removed at line «${FIXTURE_LINE}», generator at «${GENERATOR_LINE}»: ${OUTPUT: -300}; $(grep -E '^(build|image)' "${FAKE_DOCKER_LOG}")"
fi
FAKE_HELPER_STATE=1 FAKE_HELPER_FAIL=fixture _wrapped 60 config-contract.sh "${PRODUCT}"
if [[ "${OUTPUT}" == *"FAIL  builds_the_unprivileged_generator_fixture"* && ! -f "${WORK}/img/helper-check-${OWNER}-config-contract-unprivileged" \
        && ! -f "${WORK}/img/helper-check-${OWNER}-config-contract" ]]; then
    _pass "a_failed_partial_fixture_build_leaves_no_helper_image"
else
    _fail "a_failed_partial_fixture_build_leaves_no_helper_image" "exit ${STATUS}: ${OUTPUT: -300}; $(grep -E '^(build|image)' "${FAKE_DOCKER_LOG}")"
fi
FAKE_HELPER_STATE=1 FAKE_HELPER_FAIL=generator _wrapped 60 config-contract.sh "${PRODUCT}"
if [[ "${OUTPUT}" == *"FAIL  builds_the_generator"* && ! -f "${WORK}/img/helper-check-${OWNER}-config-contract" ]]; then
    _pass "a_failed_partial_generator_build_leaves_no_helper_image"
else
    _fail "a_failed_partial_generator_build_leaves_no_helper_image" "exit ${STATUS}: ${OUTPUT: -300}; $(grep -E '^(build|image)' "${FAKE_DOCKER_LOG}")"
fi
FAKE_HELPER_STATE=1 _wrapped 60 config-contract.sh "${PRODUCT}"
FIXTURE_LINE=$(grep -n "^image rm ${HELPER}-unprivileged " "${FAKE_DOCKER_LOG}" | head -n 1 | cut -d: -f1)
GENERATOR_LINE=$(grep -n "^image rm ${HELPER} " "${FAKE_DOCKER_LOG}" | head -n 1 | cut -d: -f1)
if [[ -n "${FIXTURE_LINE}" && -n "${GENERATOR_LINE}" && ${FIXTURE_LINE} -lt ${GENERATOR_LINE} \
        && ! -f "${WORK}/img/helper-check-${OWNER}-config-contract" && ! -f "${WORK}/img/helper-check-${OWNER}-config-contract-unprivileged" ]]; then
    _pass "a_successful_run_removes_the_fixture_before_the_generator_image_and_nothing_else"
else
    _fail "a_successful_run_removes_the_fixture_before_the_generator_image_and_nothing_else" "exit ${STATUS}, fixture at «${FIXTURE_LINE}», generator at «${GENERATOR_LINE}»: ${OUTPUT: -300}; $(grep -E '^image' "${FAKE_DOCKER_LOG}")"
fi

# a normal completion decides like an interrupted run: helper images that existed
# before with the id the build leaves stay, those whose id the build changed go
mkdir -p "${WORK}/img"
printf '%s\n' cached0001 > "${WORK}/img/helper-check-${OWNER}-config-contract"
printf '%s\n' cached0001 > "${WORK}/img/helper-check-${OWNER}-config-contract-unprivileged"
FAKE_HELPER_STATE=1 FAKE_HELPER_ID=cached0001 _wrapped 60 config-contract.sh "${PRODUCT}"
if [[ -f "${WORK}/img/helper-check-${OWNER}-config-contract" && -f "${WORK}/img/helper-check-${OWNER}-config-contract-unprivileged" ]] \
        && ! grep -q "^image rm ${HELPER}" "${FAKE_DOCKER_LOG}"; then
    _pass "a_normal_completion_keeps_helper_images_that_existed_before_with_the_same_id"
else
    _fail "a_normal_completion_keeps_helper_images_that_existed_before_with_the_same_id" "exit ${STATUS}: ${OUTPUT: -300}; $(grep -E '^(build|image)' "${FAKE_DOCKER_LOG}")"
fi
rm -f "${WORK}/img/helper-check-${OWNER}-config-contract" "${WORK}/img/helper-check-${OWNER}-config-contract-unprivileged"
printf '%s\n' cached0001 > "${WORK}/img/helper-check-${OWNER}-config-contract"
printf '%s\n' cached0001 > "${WORK}/img/helper-check-${OWNER}-config-contract-unprivileged"
FAKE_HELPER_STATE=1 FAKE_HELPER_ID=rebuilt0002 _wrapped 60 config-contract.sh "${PRODUCT}"
FIXTURE_LINE=$(grep -n "^image rm ${HELPER}-unprivileged " "${FAKE_DOCKER_LOG}" | head -n 1 | cut -d: -f1)
GENERATOR_LINE=$(grep -n "^image rm ${HELPER} " "${FAKE_DOCKER_LOG}" | head -n 1 | cut -d: -f1)
if [[ -n "${FIXTURE_LINE}" && -n "${GENERATOR_LINE}" && ${FIXTURE_LINE} -lt ${GENERATOR_LINE} \
        && ! -f "${WORK}/img/helper-check-${OWNER}-config-contract" && ! -f "${WORK}/img/helper-check-${OWNER}-config-contract-unprivileged" ]]; then
    _pass "a_normal_completion_removes_helper_images_whose_id_the_build_changed"
else
    _fail "a_normal_completion_removes_helper_images_whose_id_the_build_changed" "exit ${STATUS}, fixture at «${FIXTURE_LINE}», generator at «${GENERATOR_LINE}»: ${OUTPUT: -300}; $(grep -E '^image' "${FAKE_DOCKER_LOG}")"
fi
rm -f "${WORK}/img/helper-check-${OWNER}-config-contract" "${WORK}/img/helper-check-${OWNER}-config-contract-unprivileged"

echo "==> Ownership contract: INT, a second INT and a foreign tag"

# the INT of a terminal is handled like TERM, with the status 130: during the
# build the tag that the build created is removed, during the contract the
# containers of the run are found by the label of the run and removed by their
# ids, and the private image is removed
SIG=INT FAKE_BUILD_SLEEP=3 _wrapped 1 image-contract.sh "${PRODUCT}"
if [[ ${STATUS} -eq 130 && ! -f "${WORK}/img/check" && ! -f "${WORK}/img/early" ]] && grep -q "^image rm ${TAG}" "${FAKE_DOCKER_LOG}"; then
    _pass "an_int_during_the_build_removes_the_private_image_and_exits_with_130"
else
    _fail "an_int_during_the_build_removes_the_private_image_and_exits_with_130" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
fi
rm -f "${WORK}/int-run" "${WORK}/int-run-done" "${WORK}/int-run-done.early"
SIG=INT FAKE_RUN_SLEEP=3 FAKE_RUN_SLEEP_ON=--entrypoint FAKE_RUN_MARK="${WORK}/int-run" FAKE_RUN_DONE="${WORK}/int-run-done" FAKE_SWEEP="${SWEPT}" _wrapped 1 image-contract.sh "${PRODUCT}"
RUN_LABEL=$(grep -o -m 1 -E -e "--filter label=${REPO}.e2e-run=[^ ]+" "${FAKE_DOCKER_LOG}")
if [[ ${STATUS} -eq 130 && -f "${WORK}/int-run" && ! -f "${WORK}/int-run-done.early" && ! -f "${WORK}/img/check" && -n "${RUN_LABEL}" ]] \
        && grep -q "^ps -a --quiet --no-trunc ${RUN_LABEL}" "${FAKE_DOCKER_LOG}" \
        && grep -q "^rm -fv ${SWEPT}" "${FAKE_DOCKER_LOG}" && grep -q "^image rm ${TAG}" "${FAKE_DOCKER_LOG}"; then
    _pass "an_int_during_the_contract_removes_the_containers_of_the_run_and_the_image_and_exits_with_130"
else
    _fail "an_int_during_the_contract_removes_the_containers_of_the_run_and_the_image_and_exits_with_130" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# _second_int <lock file> <command> [argument ...]: the command under the nested
# timeouts of the second-signal cases with INT: the inner one delivers the first INT
# to the command alone after 1 s, while a container command runs, the outer one,
# which owns the process group, the second to the group after 3.5 s, while a removal
# runs; the lock is probed from outside during the removal and after the second INT
_second_int() {
    local lock="$1" index
    shift
    rm -f "${WORK}/rm-started" "${WORK}/rm-done" "${WORK}/held-before" "${WORK}/held-after" "${WORK}/second-run" "${WORK}/second-run-done" "${WORK}/second-run-done.early"
    : > "${FAKE_DOCKER_LOG}"
    mkdir -p "${WORK}/img"
    rm -f "${WORK}/img/check" "${WORK}/img/ls-count"
    (
        for index in $(seq 150); do
            [[ -f "${WORK}/rm-started" ]] && break
            command -p sleep 0.1
        done
        if ( flock -n 8 ) 8> "${lock}"; then echo 0 > "${WORK}/held-before"; else echo 1 > "${WORK}/held-before"; fi
        command -p sleep 2
        if ( flock -n 8 ) 8> "${lock}"; then echo 0 > "${WORK}/held-after"; else echo 1 > "${WORK}/held-after"; fi
    ) &
    local probe=$!
    (cd "${ROOT}" && timeout --preserve-status --signal=INT 3.5 timeout --foreground --preserve-status --signal=INT 1 "$@" > "${WORK}/second-int.out" 2>&1)
    STATUS=$?
    wait "${probe}"
    HELD_BEFORE=$(cat "${WORK}/held-before" 2> /dev/null || echo unknown)
    HELD_AFTER_SECOND=$(cat "${WORK}/held-after" 2> /dev/null || echo unknown)
    FREE=0
    ( flock -n 8 ) 8> "${lock}" && FREE=1
}

# a second INT during the cleanup does not end it: the removal that runs completes,
# the lock stays held while the cleanup runs, also after the second INT, the removal
# of the image still follows, the lock is free afterwards, and the status of the
# first INT is kept
FAKE_IMAGE_STATE="${WORK}/img" PRIVATE_LOCK_WAIT=1 FAKE_RUN_SLEEP=2 FAKE_RUN_SLEEP_ON=--entrypoint FAKE_RUN_MARK="${WORK}/second-run" FAKE_RUN_DONE="${WORK}/second-run-done" FAKE_SWEEP="${SWEPT}" \
    FAKE_RM_SLEEP=3 FAKE_RM_SLEEP_ON="${SWEPT}" FAKE_RM_MARK="${WORK}/rm-started" FAKE_RM_DONE="${WORK}/rm-done" \
    _second_int "${E2E_LOCK_DIR}/check-image.lock" bash "${ROOT}/tests/image-contract.sh" "${PRODUCT}"
if [[ ${STATUS} -eq 130 && ${HELD_BEFORE} == 1 && ${HELD_AFTER_SECOND} == 1 && ${FREE} -eq 1 && -f "${WORK}/rm-done" && -f "${WORK}/second-run" && ! -f "${WORK}/second-run-done.early" && ! -f "${WORK}/img/check" ]] \
        && grep -q "^image rm ${TAG}" "${FAKE_DOCKER_LOG}"; then
    _pass "a_second_int_during_the_cleanup_does_not_end_it_and_keeps_the_lock_and_the_status"
else
    _fail "a_second_int_during_the_cleanup_does_not_end_it_and_keeps_the_lock_and_the_status" "exit ${STATUS}, lock held before ${HELD_BEFORE} after the second INT ${HELD_AFTER_SECOND}, free ${FREE}, removal done $([[ -f "${WORK}/rm-done" ]] && echo yes || echo no), image $([[ -f "${WORK}/img/check" ]] && echo left || echo removed): $(tail -n 5 "${WORK}/second-int.out"); $(grep -E '^(rm|image rm)' "${FAKE_DOCKER_LOG}")"
fi

# a tag of the same family that this run did not build is neither looked up nor
# removed, while the own tag is removed
printf '%s\n' foreign01 > "${WORK}/foreign-tag"
FAKE_FOREIGN="${WORK}/foreign-tag" _wrapped 30 image-contract.sh "${PRODUCT}"
if [[ -f "${WORK}/foreign-tag" && ! -f "${WORK}/img/check" ]] && ! grep -q "0000beef" "${FAKE_DOCKER_LOG}" \
        && grep -q "^image rm ${TAG}" "${FAKE_DOCKER_LOG}"; then
    _pass "a_foreign_tag_of_the_same_family_is_neither_looked_up_nor_removed_while_the_own_tag_is_removed"
else
    _fail "a_foreign_tag_of_the_same_family_is_neither_looked_up_nor_removed_while_the_own_tag_is_removed" "exit ${STATUS}, foreign tag $([[ -f "${WORK}/foreign-tag" ]] && echo kept || echo removed): $(grep -E '^(image|compose)' "${FAKE_DOCKER_LOG}")"
fi
rm -f "${WORK}/foreign-tag"

echo ""
echo "==> Ownership contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi
