#!/usr/bin/env bash
# Shared helpers, sourced by scripts/0*.sh.

set -euo pipefail

log() {
  echo "[$(date '+%H:%M:%S')] $*"
}

warn() {
  echo "[$(date '+%H:%M:%S')] [WARN] $*" >&2
}

die() {
  echo "[$(date '+%H:%M:%S')] [ERROR] $*" >&2
  exit 1
}

require_binary() {
  local bin
  for bin in "$@"; do
    command -v "${bin}" >/dev/null 2>&1 || die "${bin} not found in PATH"
  done
}

require_root() {
  [[ $EUID -eq 0 ]] || die "This script must be run as root"
}

require_cluster() {
  kubectl cluster-info >/dev/null 2>&1 || die "Cannot reach Kubernetes cluster"
}

ensure_namespace() {
  local namespace="$1"

  if ! kubectl get namespace "${namespace}" >/dev/null 2>&1; then
    log "Creating namespace: ${namespace}"
    kubectl create namespace "${namespace}"
  else
    log "Namespace exists: ${namespace}"
  fi
}

apply_kustomization() {
  local path="$1"
  shift
  [[ -d "${path}" ]] || die "Kustomization path not found: ${path}"
  log "Applying: ${path}"
  kubectl apply -k "${path}" "$@"
}

# k3s_install_version <requested>
# Prints the version to give get.k3s.io: the requested one, unless the
# installed k3s is newer. system-upgrade-controller patches nodes past the
# pinned version, and a re-run must not put the older binary back.
k3s_install_version() {
  local requested="$1" bin="${K3S_BIN:-/usr/local/bin/k3s}" installed newest
  if [[ ! -e "${bin}" ]]; then
    echo "${requested}"
    return 0
  fi
  installed="$("${bin}" --version | awk 'NR==1 {print $3}')" || installed=""
  [[ "${installed}" == v[0-9]* ]] || die "Cannot read the installed K3s version from ${bin}"
  # sort -V puts "~rc1" before the final release; "-rc1" would sort after it.
  newest="$(printf '%s\n' "${requested/-rc/~rc}" "${installed/-rc/~rc}" | sort -V | tail -n 1)"
  newest="${newest/~rc/-rc}"
  if [[ "${newest}" == "${installed}" && "${installed}" != "${requested}" ]]; then
    warn "Installed K3s ${installed} is newer than ${requested}; keeping ${installed}"
    echo "${installed}"
  else
    echo "${requested}"
  fi
}

section_header() {
  local title="$1"
  echo ""
  echo "================================================================================"
  echo "  ${title}"
  echo "================================================================================"
}

step_header() {
  local step_num="$1"
  local description="$2"
  log "Step ${step_num}: ${description}"
}
