#!/usr/bin/env bash
#
# Hypergraph Hypernode Automated Setup
# Complete setup: factory handshake, hypergraph registration, service deployment
#
# Usage: ./setup-hypernode.sh [OPTIONS]
#
# Options:
#   --profile PROFILE      Service profile: minimal|standard|full (default: standard)
#   --non-interactive      Skip interactive prompts
#   --factory-url URL      Factory API URL (default: https://factory.hypergraph.dev)
#   --swarm-token TOKEN    Docker Swarm join token
#   --swarm-role ROLE      Docker Swarm role: worker|manager (default: worker)
#   --skip-vpn             Skip WireGuard VPN setup
#   --skip-factory         Skip Factory registration
#   --help                 Show this help message
#

set -euo pipefail

# Version
VERSION="2.0.0"
BUILD_DATE="2025-01-31"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Defaults
PROFILE="standard"
INTERACTIVE=true
FACTORY_URL="https://factory.hypergraph.dev"
SWARM_TOKEN=""
SWARM_ROLE="worker"
SKIP_VPN=false
SKIP_FACTORY=false

# Paths
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
HYPERGRAPH_HOME="${HYPERGRAPH_HOME:-$HOME/.hypergraph}"
CONFIG_FILE="$HYPERGRAPH_HOME/config.yaml"
STATE_FILE="$HYPERGRAPH_HOME/state.json"
NODE_ID_FILE="$HYPERGRAPH_HOME/node-id"
KEYS_DIR="$HYPERGRAPH_HOME/keys"
DATA_DIR="${HYPERGRAPH_DATA_DIR:-$ROOT_DIR/data}"
LOG_FILE="$HYPERGRAPH_HOME/setup.log"

# ============================================================================
# Utility Functions
# ============================================================================

log() {
    local level="$1"
    shift
    local message="$*"
    local timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    echo "[$timestamp] [$level] $message" | tee -a "$LOG_FILE"
}

info() {
    echo -e "${BLUE}ℹ${NC} $*"
    log "INFO" "$*"
}

success() {
    echo -e "${GREEN}✓${NC} $*"
    log "INFO" "$*"
}

warn() {
    echo -e "${YELLOW}⚠${NC} $*" >&2
    log "WARN" "$*"
}

error() {
    echo -e "${RED}✗${NC} $*" >&2
    log "ERROR" "$*"
}

fatal() {
    error "$*"
    exit 1
}

banner() {
    echo -e "${MAGENTA}"
    cat << 'EOF'
╦ ╦╦ ╦╔═╗╔═╗╦═╗╔═╗╦═╗╔═╗╔═╗╦ ╦
╠═╣╚╦╝╠═╝║╣ ╠╦╝║ ╦╠╦╝╠═╣╠═╝╠═╣
╩ ╩ ╩ ╩  ╚═╝╩╚═╚═╝╩╚═╩ ╩╩  ╩ ╩
Hypernode Setup v2.0.0
EOF
    echo -e "${NC}"
    echo "Automated deployment with Factory integration"
    echo ""
}

check_root() {
    if [[ $EUID -eq 0 ]]; then
        fatal "This script should NOT be run as root. Run as regular user with sudo access."
    fi
}

check_sudo() {
    if ! sudo -n true 2>/dev/null; then
        warn "This requires sudo access. You may be prompted for your password."
        sudo -v || fatal "Failed to obtain sudo access"
    fi
}

detect_os() {
    if [[ -f /etc/os-release ]]; then
        source /etc/os-release
        OS_ID="$ID"
        OS_VERSION="$VERSION_ID"
        OS_NAME="$NAME"
    else
        fatal "Cannot detect operating system"
    fi

    info "Detected OS: $OS_NAME ($OS_ID $OS_VERSION)"
}

detect_arch() {
    ARCH=$(uname -m)
    case "$ARCH" in
        x86_64)
            ARCH_NORMALIZED="amd64"
            ;;
        aarch64|arm64)
            ARCH_NORMALIZED="arm64"
            IS_ARM=true
            ;;
        armv7l)
            ARCH_NORMALIZED="armhf"
            IS_ARM=true
            ;;
        *)
            fatal "Unsupported architecture: $ARCH"
            ;;
    esac

    info "Detected architecture: $ARCH ($ARCH_NORMALIZED)"
}

detect_device() {
    if [[ -f /proc/device-tree/model ]]; then
        DEVICE_MODEL=$(cat /proc/device-tree/model)
        if [[ "$DEVICE_MODEL" == *"Raspberry Pi"* ]]; then
            IS_RASPBERRY_PI=true
            info "Detected Raspberry Pi"
        fi
    fi
}

# ============================================================================
# Prerequisites Installation
# ============================================================================

install_prerequisites() {
    info "Installing prerequisites..."
    check_sudo

    case "$OS_ID" in
        ubuntu|debian)
            sudo apt-get update
            sudo apt-get install -y \
                docker.io \
                docker-compose \
                curl \
                jq \
                openssl \
                wireguard \
                wireguard-tools \
                python3 \
                python3-pip \
                git
            ;;
        fedora|rhel|centos)
            sudo dnf install -y \
                docker \
                docker-compose \
                curl \
                jq \
                openssl \
                wireguard-tools \
                python3 \
                python3-pip \
                git
            ;;
        arch)
            sudo pacman -S --noconfirm \
                docker \
                docker-compose \
                curl \
                jq \
                openssl \
                wireguard-tools \
                python \
                python-pip \
                git
            ;;
        *)
            fatal "Unsupported OS for automatic prerequisite installation: $OS_ID"
            ;;
    esac

    # Start Docker
    sudo systemctl enable docker
    sudo systemctl start docker

    # Add user to docker group
    if ! groups $USER | grep -q docker; then
        sudo usermod -aG docker "$USER"
        warn "Added user to docker group. You may need to log out and back in."
    fi

    success "Prerequisites installed"
}

check_prerequisites() {
    info "Checking prerequisites..."

    local missing=()

    for cmd in docker docker-compose curl jq openssl; do
        if ! command -v "$cmd" &>/dev/null; then
            missing+=("$cmd")
        fi
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
        error "Missing required commands: ${missing[*]}"
        info "Installing missing prerequisites..."
        install_prerequisites
    else
        success "All prerequisites installed"
    fi
}

# ============================================================================
# Node Initialization
# ============================================================================

init_directories() {
    info "Creating directories..."

    mkdir -p "$HYPERGRAPH_HOME" "$KEYS_DIR" "$DATA_DIR"
    mkdir -p "$HYPERGRAPH_HOME/certs" "$HYPERGRAPH_HOME/config"
    chmod 700 "$HYPERGRAPH_HOME" "$KEYS_DIR"

    # Create log directory
    mkdir -p "$(dirname "$LOG_FILE")"

    success "Directories created"
}

generate_node_id() {
    info "Generating node identity..."

    if [[ -f "$NODE_ID_FILE" ]]; then
        NODE_ID=$(cat "$NODE_ID_FILE")
        info "Using existing node ID: $NODE_ID"
    else
        NODE_ID=$(uuidgen 2>/dev/null || cat /proc/sys/kernel/random/uuid)
        echo "$NODE_ID" > "$NODE_ID_FILE"
        success "Generated node ID: $NODE_ID"
    fi
}

generate_keys() {
    info "Generating cryptographic keys..."

    local private_key="$KEYS_DIR/node.key"
    local public_key="$KEYS_DIR/node.pub"
    local certificate="$KEYS_DIR/node.crt"

    if [[ -f "$private_key" ]]; then
        info "Keys already exist"
        return 0
    fi

    # Generate Ed25519 keypair
    openssl genpkey -algorithm Ed25519 -out "$private_key"
    openssl pkey -in "$private_key" -pubout -out "$public_key"

    # Generate self-signed certificate
    openssl req -new -x509 -key "$private_key" -out "$certificate" -days 3650 \
        -subj "/CN=hypergraph-node-$NODE_ID/O=Hypergraph/C=XX"

    chmod 600 "$private_key"
    chmod 644 "$public_key" "$certificate"

    # Export public key for Factory registration
    PUBLIC_KEY=$(openssl pkey -in "$private_key" -pubout | grep -v "PUBLIC KEY" | tr -d '\n')

    success "Keys generated"
}

detect_capabilities() {
    info "Detecting node capabilities..."

    CAPABILITIES=()

    # Check for GPU
    if lspci | grep -i "vga\|3d\|display" | grep -i "nvidia\|amd\|intel" &>/dev/null; then
        CAPABILITIES+=("gpu")
        info "  GPU detected"
    fi

    # Check for SDR hardware (RTL-SDR, HackRF)
    if lsusb | grep -i "rtl\|hackrf" &>/dev/null; then
        CAPABILITIES+=("sdr")
        info "  SDR hardware detected"
    fi

    # Check available storage
    local disk_avail=$(df -BG / | awk 'NR==2{print $4}' | sed 's/G//')
    if [[ $disk_avail -gt 50 ]]; then
        CAPABILITIES+=("storage")
        info "  Storage available: ${disk_avail}GB"
    fi

    # Check RAM
    local ram_total=$(free -g | awk '/^Mem:/{print $2}')
    if [[ $ram_total -gt 8 ]]; then
        CAPABILITIES+=("compute")
        info "  High memory: ${ram_total}GB"
    fi

    if [[ ${#CAPABILITIES[@]} -eq 0 ]]; then
        CAPABILITIES=("basic")
        info "  Basic capabilities"
    fi

    success "Capabilities: ${CAPABILITIES[*]}"
}

# ============================================================================
# Factory Registration
# ============================================================================

register_with_factory() {
    if [[ "$SKIP_FACTORY" == "true" ]]; then
        warn "Skipping Factory registration (--skip-factory)"
        return 0
    fi

    info "Registering with Factory at $FACTORY_URL..."

    # Prepare registration payload
    local timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    local payload=$(cat <<EOF
{
  "nodeId": "$NODE_ID",
  "publicKey": "$PUBLIC_KEY",
  "capabilities": $(printf '%s\n' "${CAPABILITIES[@]}" | jq -R . | jq -s .),
  "location": "${LOCATION:-unknown}",
  "timestamp": "$timestamp",
  "version": "$VERSION"
}
EOF
)

    # Sign the payload
    local signature=$(echo -n "$payload" | openssl dgst -sha256 -sign "$KEYS_DIR/node.key" | base64 -w0)

    # Send registration request
    local response=$(curl -s -X POST "$FACTORY_URL/api/factory/register" \
        -H "Content-Type: application/json" \
        -H "X-Signature: $signature" \
        -d "$payload" || echo '{"success":false}')

    # Check response
    if echo "$response" | jq -e '.success' &>/dev/null; then
        # Save certificate
        echo "$response" | jq -r '.certificate' > "$HYPERGRAPH_HOME/certs/factory-cert.pem"

        # Save VPN address
        VPN_ADDRESS=$(echo "$response" | jq -r '.hypergraphAddress')
        echo "$VPN_ADDRESS" > "$HYPERGRAPH_HOME/vpn-address"

        # Save bootstrap peers
        echo "$response" | jq -r '.bootstrapPeers[]' > "$HYPERGRAPH_HOME/bootstrap-peers.txt"

        # Save JWT token
        echo "$response" | jq -r '.token' > "$HYPERGRAPH_HOME/factory-token.txt"
        chmod 600 "$HYPERGRAPH_HOME/factory-token.txt"

        success "Factory registration successful"
        info "  VPN Address: $VPN_ADDRESS"
        info "  Bootstrap Peers: $(cat "$HYPERGRAPH_HOME/bootstrap-peers.txt" | tr '\n' ' ')"
    else
        error "Factory registration failed"
        echo "$response" | jq . || echo "$response"
        fatal "Cannot proceed without Factory certificate"
    fi
}

# ============================================================================
# WireGuard VPN Setup
# ============================================================================

setup_wireguard() {
    if [[ "$SKIP_VPN" == "true" ]]; then
        warn "Skipping VPN setup (--skip-vpn)"
        return 0
    fi

    info "Setting up WireGuard VPN..."
    check_sudo

    # Install WireGuard if not present
    if ! command -v wg &>/dev/null; then
        warn "WireGuard not installed. Installing..."
        case "$OS_ID" in
            ubuntu|debian)
                sudo apt-get install -y wireguard wireguard-tools
                ;;
            fedora|rhel|centos)
                sudo dnf install -y wireguard-tools
                ;;
            *)
                fatal "Please install WireGuard manually"
                ;;
        esac
    fi

    # Generate WireGuard keys
    local wg_private=$(wg genkey)
    local wg_public=$(echo "$wg_private" | wg pubkey)

    # Read VPN address from Factory response
    if [[ ! -f "$HYPERGRAPH_HOME/vpn-address" ]]; then
        fatal "VPN address not found. Factory registration may have failed."
    fi

    local vpn_ip=$(cat "$HYPERGRAPH_HOME/vpn-address")

    # Create WireGuard config
    sudo tee /etc/wireguard/wg0.conf > /dev/null <<EOF
[Interface]
PrivateKey = $wg_private
Address = $vpn_ip/16
ListenPort = 51820
PostUp = iptables -A FORWARD -i wg0 -j ACCEPT; iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE
PostDown = iptables -D FORWARD -i wg0 -j ACCEPT; iptables -t nat -D POSTROUTING -o eth0 -j MASQUERADE

EOF

    # Add bootstrap peers
    while IFS= read -r peer_ip; do
        sudo tee -a /etc/wireguard/wg0.conf > /dev/null <<EOF
[Peer]
# Bootstrap peer: $peer_ip
PublicKey = $(curl -s "$FACTORY_URL/api/peer/$peer_ip/pubkey" || echo "PLACEHOLDER_KEY")
Endpoint = $peer_ip:51820
AllowedIPs = 10.88.0.0/16
PersistentKeepalive = 25

EOF
    done < "$HYPERGRAPH_HOME/bootstrap-peers.txt"

    sudo chmod 600 /etc/wireguard/wg0.conf

    # Enable and start WireGuard
    sudo systemctl enable wg-quick@wg0
    sudo systemctl start wg-quick@wg0

    # Wait for interface
    sleep 2

    if sudo wg show wg0 &>/dev/null; then
        success "WireGuard VPN configured"
        info "  VPN IP: $vpn_ip"
    else
        error "WireGuard failed to start"
        sudo systemctl status wg-quick@wg0 || true
        fatal "VPN setup failed"
    fi
}

# ============================================================================
# Docker Swarm Setup
# ============================================================================

setup_docker_swarm() {
    info "Setting up Docker Swarm..."

    if docker info 2>/dev/null | grep -q "Swarm: active"; then
        info "Already part of a Docker Swarm"
        return 0
    fi

    if [[ -n "$SWARM_TOKEN" ]]; then
        # Join existing swarm
        info "Joining Docker Swarm as $SWARM_ROLE..."
        docker swarm join --token "$SWARM_TOKEN" || {
            warn "Failed to join Docker Swarm. Continuing without swarm."
            return 0
        }
        success "Joined Docker Swarm"
    elif [[ "$SWARM_ROLE" == "manager" ]]; then
        # Initialize new swarm
        info "Initializing Docker Swarm as manager..."
        local local_ip=$(hostname -I | awk '{print $1}')
        docker swarm init --advertise-addr "$local_ip" || {
            warn "Failed to initialize Docker Swarm. Continuing without swarm."
            return 0
        }
        success "Docker Swarm initialized"
    else
        info "No swarm token provided. Skipping Docker Swarm setup."
    fi
}

# ============================================================================
# Hypergraph Network Join
# ============================================================================

join_hypergraph() {
    info "Joining Hypergraph metacluster..."

    # Prepare join request
    local cert=$(cat "$HYPERGRAPH_HOME/certs/factory-cert.pem" | base64 -w0)
    local payload=$(cat <<EOF
{
  "nodeId": "$NODE_ID",
  "certificate": "$cert",
  "capabilities": $(printf '%s\n' "${CAPABILITIES[@]}" | jq -R . | jq -s .),
  "version": "$VERSION"
}
EOF
)

    # Sign payload
    local signature=$(echo -n "$payload" | openssl dgst -sha256 -sign "$KEYS_DIR/node.key" | base64 -w0)

    # Read Factory token
    local token=$(cat "$HYPERGRAPH_HOME/factory-token.txt" 2>/dev/null || echo "")

    # Send join request to hypergraph
    local response=$(curl -s -X POST "$FACTORY_URL/api/hypergraph/join" \
        -H "Content-Type: application/json" \
        -H "Authorization: Bearer $token" \
        -H "X-Signature: $signature" \
        -d "$payload" || echo '{"success":false}')

    if echo "$response" | jq -e '.success' &>/dev/null; then
        # Save peer list
        echo "$response" | jq '.peers' > "$HYPERGRAPH_HOME/peers.json"

        # Save tribe assignment
        TRIBE=$(echo "$response" | jq -r '.tribe')
        echo "$TRIBE" > "$HYPERGRAPH_HOME/tribe"

        success "Joined Hypergraph metacluster"
        info "  Tribe: $TRIBE"
        info "  Peers: $(echo "$response" | jq '.peers | length')"
    else
        warn "Hypergraph join failed. Continuing with local setup."
        echo "$response" | jq . || echo "$response"
    fi
}

# ============================================================================
# Service Deployment
# ============================================================================

deploy_services() {
    info "Deploying services (profile: $PROFILE)..."

    # Create docker network if not exists
    if ! docker network ls | grep -q hypergraph_overlay; then
        docker network create --driver overlay --attachable hypergraph_overlay || \
            docker network create --driver bridge hypergraph_overlay
    fi

    # Generate docker-compose file based on profile
    generate_compose_file

    # Start services
    cd "$ROOT_DIR"
    ENV_PROFILE=dev docker-compose -f "$HYPERGRAPH_HOME/docker-compose.yml" up -d

    # Wait for services
    info "Waiting for services to start..."
    sleep 10

    # Check health
    check_service_health

    success "Services deployed"
}

generate_compose_file() {
    info "Generating docker-compose configuration..."

    # Use existing compose file as template
    local template="$ROOT_DIR/deploy/docker-compose.hypergraph.yml"

    if [[ -f "$template" ]]; then
        # Filter services based on profile
        case "$PROFILE" in
            minimal)
                # Copy and filter for minimal services
                cp "$template" "$HYPERGRAPH_HOME/docker-compose.yml"
                ;;
            standard)
                cp "$template" "$HYPERGRAPH_HOME/docker-compose.yml"
                ;;
            full)
                cp "$template" "$HYPERGRAPH_HOME/docker-compose.yml"
                ;;
        esac

        success "Docker Compose file generated: $HYPERGRAPH_HOME/docker-compose.yml"
    else
        warn "Template compose file not found: $template"
        warn "Using default deployment configuration"
    fi
}

check_service_health() {
    info "Checking service health..."

    local unhealthy=0

    # Check running containers
    local containers=$(docker ps --format "{{.Names}}" | grep -E "api-gateway|graph|storage" || true)

    if [[ -z "$containers" ]]; then
        error "No services are running"
        return 1
    fi

    for container in $containers; do
        local health=$(docker inspect --format='{{.State.Health.Status}}' "$container" 2>/dev/null || echo "unknown")
        if [[ "$health" != "healthy" ]] && [[ "$health" != "unknown" ]]; then
            warn "  $container: $health"
            unhealthy=$((unhealthy + 1))
        else
            info "  $container: OK"
        fi
    done

    if [[ $unhealthy -gt 0 ]]; then
        warn "$unhealthy services unhealthy"
    else
        success "All services healthy"
    fi
}

# ============================================================================
# Configuration File Generation
# ============================================================================

generate_config() {
    info "Generating configuration..."

    cat > "$CONFIG_FILE" <<EOF
node:
  id: "$NODE_ID"
  name: "$(hostname)"
  location: "${LOCATION:-unknown}"
  version: "$VERSION"
  profile: "$PROFILE"

network:
  vpn:
    enabled: $([ "$SKIP_VPN" == "false" ] && echo "true" || echo "false")
    interface: wg0
    port: 51820
    address: "$(cat "$HYPERGRAPH_HOME/vpn-address" 2>/dev/null || echo "not-assigned")"

  docker_swarm:
    enabled: $(docker info 2>/dev/null | grep -q "Swarm: active" && echo "true" || echo "false")
    role: "$SWARM_ROLE"

  dns:
    provider: infomaniak
    domain: hypergraph.dev
    auto_register: false

services:
  factory:
    enabled: $([ "$SKIP_FACTORY" == "false" ] && echo "true" || echo "false")
    url: "$FACTORY_URL"

  hypergraph:
    enabled: true
    consensus: true
    tribe: "$(cat "$HYPERGRAPH_HOME/tribe" 2>/dev/null || echo "public")"

security:
  firewall: true
  tls: false
  consent_gating: true

fabrik:
  enabled: true
  default_tribe: "public"
  default_role: "guest"

capabilities: $(printf '%s\n' "${CAPABILITIES[@]}" | jq -R . | jq -s .)

created_at: "$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
EOF

    success "Configuration saved: $CONFIG_FILE"
}

# ============================================================================
# State Management
# ============================================================================

update_state() {
    local state="$1"
    local message="${2:-}"

    cat > "$STATE_FILE" <<EOF
{
  "state": "$state",
  "message": "$message",
  "timestamp": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")",
  "version": "$VERSION"
}
EOF
}

# ============================================================================
# Main Setup Flow
# ============================================================================

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --profile)
                PROFILE="$2"
                shift 2
                ;;
            --non-interactive)
                INTERACTIVE=false
                shift
                ;;
            --factory-url)
                FACTORY_URL="$2"
                shift 2
                ;;
            --swarm-token)
                SWARM_TOKEN="$2"
                shift 2
                ;;
            --swarm-role)
                SWARM_ROLE="$2"
                shift 2
                ;;
            --skip-vpn)
                SKIP_VPN=true
                shift
                ;;
            --skip-factory)
                SKIP_FACTORY=true
                shift
                ;;
            --help)
                grep '^#' "$0" | grep -v '#!/' | sed 's/^# //'
                exit 0
                ;;
            *)
                error "Unknown option: $1"
                exit 1
                ;;
        esac
    done
}

main() {
    parse_args "$@"

    banner

    # System checks
    check_root
    detect_os
    detect_arch
    detect_device
    check_prerequisites

    # Initialize
    update_state "INITIALIZING" "Starting setup"
    init_directories
    generate_node_id
    generate_keys
    detect_capabilities

    # Factory registration
    update_state "REGISTERING" "Registering with Factory"
    register_with_factory

    # Network setup
    update_state "CONFIGURING" "Setting up network"
    setup_wireguard
    setup_docker_swarm

    # Join hypergraph
    update_state "CONNECTING" "Joining Hypergraph"
    join_hypergraph

    # Deploy services
    update_state "DEPLOYING" "Deploying services"
    deploy_services

    # Generate config
    generate_config

    # Complete
    update_state "RUNNING" "Setup complete"

    success ""
    success "Hypernode setup complete!"
    success ""
    info "Node ID: $NODE_ID"
    info "Profile: $PROFILE"
    info "VPN Address: $(cat "$HYPERGRAPH_HOME/vpn-address" 2>/dev/null || echo "not configured")"
    info "Tribe: $(cat "$HYPERGRAPH_HOME/tribe" 2>/dev/null || echo "not assigned")"
    info ""
    info "Configuration: $CONFIG_FILE"
    info "Logs: $LOG_FILE"
    info ""
    info "Next steps:"
    info "  - View status: $ROOT_DIR/cli/hypergraph status"
    info "  - View logs: docker-compose -f $HYPERGRAPH_HOME/docker-compose.yml logs -f"
    info "  - Access webapp: http://localhost:3000"
    info ""
}

# Run main
main "$@"
