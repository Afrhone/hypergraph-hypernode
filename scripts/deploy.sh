#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")"/.. && pwd)"
cd "${DIR}"
ENGINE="$("${DIR}/scripts/detect.sh")"
PROFILE="${ENV_PROFILE:-dev}"
ENV_PROFILE="${PROFILE}"
ENV_FILE=".env.${PROFILE}"
ENV_PATH="${DIR}/${ENV_FILE}"
if [[ ! -f "${ENV_PATH}" ]]; then
  echo "[!] Missing ${ENV_PATH}. Run ./scripts/secrets.sh first." >&2
  exit 1
fi
# Resolve compose file (prefer hypergraph bundle)
COMPOSE_FILE="${COMPOSE_FILE:-}"
if [[ -z "${COMPOSE_FILE}" ]]; then
  if [[ -f "deploy/docker-compose.yml" ]]; then
    COMPOSE_FILE="deploy/docker-compose.yml"
  elif [[ -f "deploy/docker-compose.hypergraph.yml" ]]; then
    COMPOSE_FILE="deploy/docker-compose.hypergraph.yml"
  else
    echo "[!] No compose file found (expected deploy/docker-compose.yml or deploy/docker-compose.hypergraph.yml)." >&2
    exit 1
  fi
fi
COMPOSE=""
if [[ "${ENGINE}" == "docker" ]]; then
  if docker compose version >/dev/null 2>&1; then
    COMPOSE="docker compose"
  elif command -v docker-compose >/dev/null 2>&1; then
    COMPOSE="docker-compose"
  else
    echo "[!] docker compose plugin not available. Install docker-compose or upgrade Docker." >&2
    exit 1
  fi
elif [[ "${ENGINE}" == "podman" ]]; then
  if command -v podman-compose >/dev/null 2>&1; then
    COMPOSE="podman-compose"
  else
    COMPOSE="podman compose"
  fi
else
  COMPOSE="${ENGINE} compose"
fi

# Legacy docker-compose (v1) is unmaintained and can throw KeyError: 'ContainerConfig'
# when recreating containers built with modern Docker/BuildKit. Require Compose v2
# unless explicitly overridden.
if [[ "${COMPOSE}" == "docker-compose" ]]; then
  VERSION="$(${COMPOSE} version --short 2>/dev/null || true)"
  echo "[!] Legacy docker-compose detected${VERSION:+ (${VERSION})}. Install the docker compose plugin (v2) to avoid 'ContainerConfig' errors." >&2
  if [[ "${USE_COMPOSE_V1:-0}" != "1" ]]; then
    echo "[!] Aborting: install docker compose v2 or set USE_COMPOSE_V1=1 to force the legacy client." >&2
    exit 1
  fi
  echo "[warn] Proceeding with docker-compose v1 because USE_COMPOSE_V1=1 is set." >&2
fi

export ENV_PROFILE
set -x
if [[ "${COMPOSE}" == "docker compose" ]]; then
  docker compose --project-directory "${DIR}" -f "${COMPOSE_FILE}" --env-file "${ENV_PATH}" "$@"
else
  ${COMPOSE} -f "${COMPOSE_FILE}" --env-file "${ENV_PATH}" "$@"
fi
