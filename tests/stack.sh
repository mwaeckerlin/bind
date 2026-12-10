# Sourced by the runners of tests/: every compose stack of a runner belongs to
# the checkout. Its project name carries the hash of the path of the checkout,
# the images of the stack carry it as their tag, each container carries it as
# the label bind.e2e-owner and the run of the machine queue as
# claude.machine-run, one command of a stack runs at a time under its flock, and
# a stack is removed only after its containers were listed and every one of them
# carries this checkout; a listing that fails keeps the stack. The subnet of the
# network and the address of the test runner, which the service `configured`
# allows to transfer the zones, come from a candidate list that starts at the
# hash of the checkout: stack_network takes the first candidate that Docker
# accepts, creates the network with it, and moves on to the next candidate when
# another checkout got the same subnet first.

BIND_ROOT="$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
E2E_OWNER="$(printf '%s' "${BIND_ROOT}" | sha256sum | cut -c1-8)"
export E2E_OWNER
# the images of tests/e2e/docker-compose.yml, one set per checkout
STACK_IMAGES=()
for _image in bind bind-defaults bind-configured bind-mounted bind-recursive bind-runtime bind-proxy bind-proxy-untrusted; do
    STACK_IMAGES+=("mwaeckerlin/${_image}:e2e-${E2E_OWNER}")
done
unset _image
# the helper images that the compose file builds without a product name
STACK_IMAGES+=("bind-e2e-mounted-config:${E2E_OWNER}" "bind-e2e-test-runner:${E2E_OWNER}")

# _subnet <attempt>: the candidate <attempt> of this checkout, 10.<a>.<b>.0/24
# with <a> between 128 and 191; the ranges 10.100, 10.101, 10.231, 10.250 and
# 10.253 of the other compose files of the projects stay out
_subnet() {
    local a=$(( 128 + ( 0x${E2E_OWNER:0:2} + $1 ) % 64 )) b=$(( 0x${E2E_OWNER:2:2} ))
    E2E_SUBNET="10.${a}.${b}.0/24"
    E2E_TRANSFER="10.${a}.${b}.10"
    export E2E_SUBNET E2E_TRANSFER
}
_subnet 0

# stack_use <name> <compose file>: the project of the stack <name> of this
# checkout, under its lock, held until the runner ends
stack_use() {
    STACK_FILE="$2"
    export COMPOSE_PROJECT_NAME="$1-${E2E_OWNER}"
    local lock="${E2E_LOCK_DIR:-${BIND_ROOT}/build}/e2e-$1.lock"
    STACK_LOCK="${lock}"
    mkdir -p "$(dirname "${lock}")"
    exec 9> "${lock}"
    if ! flock -n 9; then
        echo "FAIL  another command of the stack $1 of this checkout runs"
        exit 1
    fi
}

# _owned_containers: the containers of the stack were listed, and each one carries
# the owner label of this checkout
_owned_containers() {
    local listing line
    if ! listing=$(docker ps -a --filter "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" --format '{{.ID}} {{.Label "bind.e2e-owner"}}'); then
        echo "the containers of the stack ${COMPOSE_PROJECT_NAME} could not be listed, so the stack stays" >&2
        return 1
    fi
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        if [[ "${line}" != *" "* || "${line#* }" != "${E2E_OWNER}" ]]; then
            echo "the stack ${COMPOSE_PROJECT_NAME} holds a container of another owner, or of none, and stays" >&2
            return 1
        fi
    done <<< "${listing}"
}

# _owned_resources <volume|network> <filter>: the volumes or networks that a
# listing names carry the owner label of this checkout, each of them; a listing
# that fails keeps everything. A listing by the name filter matches parts of
# names, so only the names that start with the project name and an underscore count.
_owned_resources() {
    local kind="$1" filter="$2" listing line name
    if ! listing=$(docker "${kind}" ls --filter "${filter}" --format '{{.Name}} {{.Label "bind.e2e-owner"}}'); then
        echo "the ${kind}s of the stack ${COMPOSE_PROJECT_NAME} could not be listed (${filter}), so the stack stays" >&2
        return 1
    fi
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        name="${line%% *}"
        if [[ "${filter}" == name=* && "${name}" != "${COMPOSE_PROJECT_NAME}_"* ]]; then
            continue
        fi
        if [[ "${line}" != *" "* || "${line#* }" != "${E2E_OWNER}" ]]; then
            echo "the ${kind} ${name} of the stack ${COMPOSE_PROJECT_NAME} is of another owner, or of none, and stays" >&2
            return 1
        fi
    done <<< "${listing}"
}

# stack_owned: nothing of the stack is of another owner: the containers, and the
# volumes and networks that Compose down would remove, found by the project label
# and by the name prefix of the project
stack_owned() {
    _owned_containers || return 1
    local kind
    for kind in volume network; do
        _owned_resources "${kind}" "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" || return 1
        _owned_resources "${kind}" "name=${COMPOSE_PROJECT_NAME}_" || return 1
    done
}

# stack_subnet [<first candidate>]: the first candidate subnet from <first
# candidate> on that Docker accepts for a network, as a pre-check; a probe
# network of this call holds it for a moment and is removed by the id that its
# own create returned, never by name. E2E_ATTEMPT is the candidate.
stack_subnet() {
    local probe="bind-e2e-probe-${E2E_OWNER}-$$" attempt id
    for attempt in $(seq "${1:-0}" 63); do
        _subnet "${attempt}"
        if id=$(docker network create --subnet "${E2E_SUBNET}" "${probe}" 2> /dev/null); then
            # only the network that this call created is removed, by its id
            if [[ ! "${id}" =~ ^[0-9a-f]{64}$ ]]; then
                echo "FAIL  docker network create printed no network id for the probe ${probe}: ${id}" >&2
                return 1
            fi
            docker network rm "${id}" > /dev/null || return 1
            E2E_ATTEMPT="${attempt}"
            return 0
        fi
    done
    echo "FAIL  Docker accepts none of the candidate subnets 10.128.x.0/24 to 10.191.x.0/24 for the network of the stack" >&2
    return 1
}

# stack_network [<service to build> ...]: builds the services (all without an
# argument) and creates the network of the stack with the container of the test
# runner, which holds the transfer address. The probe of stack_subnet releases
# the subnet before the network exists, so another checkout can get it first:
# Docker then refuses the network because it overlaps, and the next candidate,
# with the transfer address that belongs to it, is built and tried.
stack_network() {
    local attempt=0 out
    while true; do
        stack_subnet "${attempt}" || return 1
        docker compose -f "${STACK_FILE}" build --quiet "$@" || return 1
        if out=$(docker compose -f "${STACK_FILE}" up --no-start --no-deps test-runner 2>&1); then
            return 0
        fi
        if [[ "${out}" != *"overlap"* ]]; then
            echo "${out}" >&2
            return 1
        fi
        attempt=$((E2E_ATTEMPT + 1))
    done
}

# stack_images_down: removes the images of STACK_IMAGES that exist; an image is
# absent only when the listing succeeded and printed nothing, so a failed
# listing and a failed removal both fail
stack_images_down() {
    local image listing
    for image in "${STACK_IMAGES[@]}"; do
        if ! listing=$(docker image ls --quiet --filter "reference=${image}"); then
            echo "the image ${image} could not be looked up, so it stays" >&2
            return 1
        fi
        if [[ -n "${listing}" ]]; then
            docker image rm "${image}" > /dev/null || return 1
        fi
    done
    return 0
}

# stack_down: removes the stack of STACK_FILE with its volumes and then the
# images of this checkout, when the stack is this checkout's; a failed stack
# removal keeps the images, and a failed removal of the stack or of an image is
# the result
stack_down() {
    stack_owned || return 1
    docker compose -f "${STACK_FILE}" down --volumes --remove-orphans || return 1
    stack_images_down
}

# stack_exit: the EXIT trap of a runner; it removes the stack, a failed cleanup
# turns a green run red, and a red run keeps its status
stack_exit() {
    local status=$?
    trap - EXIT
    if ! stack_down; then
        echo "FAIL  the cleanup of the stack ${COMPOSE_PROJECT_NAME} failed" >&2
        [[ ${status} -ne 0 ]] || status=1
    fi
    exit "${status}"
}
