#!/usr/bin/env bash
# Image contract: every shipped image must be headless and carry no secret.
#
# A production image must contain nothing that lets an attacker who reaches
# code execution pivot: no shell, no perl, no busybox. The image ships the
# service binary, named-checkconf, their libraries, the init that writes the
# configuration and the configuration — nothing else. The
# control key that bind generates must be gone, otherwise a secret lies in an
# image layer of a public image.
#
# The interpreter checks run the interpreter as the container entrypoint
# instead of asking the image to look at its own filesystem: a headless image
# has no `ls` either, so a missing tool must be detected from outside. What is
# in the image is read by exporting it. `--pull=never` keeps docker from
# silently pulling a stale image from the registry when the local build is
# missing; that would test the wrong artefact.
#
# Usage: tests/image-contract.sh IMAGE...

set -uo pipefail
source "$(dirname "$0")/private-image.sh"
trap private_exit EXIT

PASS=0
FAIL=0
declare -a FAILED_NAMES

_pass() { PASS=$((PASS + 1)); echo "  PASS  ${1//:check-${PRIVATE_OWNER}/}"; }
_fail() { FAIL=$((FAIL + 1)); FAILED_NAMES+=("${1//:check-${PRIVATE_OWNER}/}"); echo "  FAIL  ${1//:check-${PRIVATE_OWNER}/}: $2"; }

# Absence of the interpreter is the pass condition, so the image itself must be
# present — otherwise every check would "pass" on a nonexistent image.
_image_exists() {
    local image="$1"
    if docker image inspect "${image}" > /dev/null 2>&1; then
        return 0
    fi
    _fail "${image}_image_exists" "image not built — run 'npm run build' first"
    return 1
}

_no_interpreter() {
    local image="$1" path="$2" name="$3" status
    shift 3
    docker run --rm --pull=never "${CONTAINER_LABELS[@]}" --entrypoint "${path}" "${image}" "$@" > /dev/null 2>&1
    status=$?
    # docker reports 127 when the program cannot be found; 126 can mean a file
    # that exists but is not executable, and 125 a failure of docker itself, so
    # only 127 shows absence
    case "${status}" in
    0) _fail "${image}_no_${name}" "${path} exists — image is not headless" ;;
    127) _pass "${image}_no_${name}" ;;
    *) _fail "${image}_no_${name}" "docker run ended with status ${status}, so the absence of ${path} was not shown" ;;
    esac
}

_contents() {
    local output container list status
    if ! output=$(docker create "${CONTAINER_LABELS[@]}" "$1" 2>&1) || ! container_id "${output}"; then
        container_error "contents of $1: docker create did not create a container: ${output}"
        return 1
    fi
    container="${CONTAINER_ID}"
    list=$(docker export "${container}" | tar -t)
    status=$?
    container_remove "${container}" "contents of $1" || return 1
    [[ ${status} -eq 0 ]] || return 1
    echo "${list}"
}

_holds() {
    local image="$1" path="$2" name="$3"
    if echo "${CONTENTS}" | grep -qx "${path}"; then
        _pass "${image}_${name}"
    else
        _fail "${image}_${name}" "${path} is not in the image"
    fi
}

_holds_not() {
    local image="$1" path="$2" name="$3"
    if echo "${CONTENTS}" | grep -qx "${path}"; then
        _fail "${image}_${name}" "${path} is in the image"
    else
        _pass "${image}_${name}"
    fi
}

_inspect() {
    local image="$1" format="$2" expected="$3" name="$4" actual
    actual=$(docker inspect --format "${format}" "${image}")
    if [[ "${actual}" == "${expected}" ]]; then
        _pass "${image}_${name}"
    else
        _fail "${image}_${name}" "${actual} instead of ${expected}"
    fi
}

echo "==> Image contract: headless images"

# the product name is read under the tag of this checkout
IMAGES=()
for image in "$@"; do
    private_image "${image}" || { echo "FAIL  the image ${image} cannot be built"; exit 1; }
    IMAGES+=("${TESTED}")
done
for image in "${IMAGES[@]}"; do
    _image_exists "${image}" || continue
    _no_interpreter "${image}" /bin/sh      sh      -c :
    _no_interpreter "${image}" /bin/bash    bash    -c :
    _no_interpreter "${image}" /bin/busybox busybox ls /
    _no_interpreter "${image}" /usr/bin/perl perl   -e 1

    CONTENTS=$(_contents "${image}")
    _holds     "${image}" usr/sbin/named       holds_the_server
    _holds     "${image}" etc/bind/named.conf  holds_the_configuration
    _holds     "${image}" usr/bin/init         holds_the_init
    _holds     "${image}" 'usr/s*bin/named-checkconf' holds_named_checkconf
    _holds     "${image}" run/bind/            holds_the_runtime_directory
    _holds     "${image}" usr/share/bind/defaults/DOMAINS records_the_build_values
    _inspect "${image}" '{{json .Config.Entrypoint}}' '["/usr/bin/init"]' init_entrypoint
    _holds_not "${image}" etc/bind/rndc.key    no_control_key
    _holds_not "${image}" sbin/apk             no_package_manager

    _inspect "${image}" '{{.Config.User}}' somebody unprivileged_user
    _inspect "${image}" '{{.Config.ExposedPorts}}' 'map[19953/tcp:{} 19953/udp:{} 9953/tcp:{} 9953/udp:{}]' service_ports
done
container_errors

echo ""
echo "==> Image contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi
