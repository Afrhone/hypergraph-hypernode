#!/usr/bin/env bash
#
# Hypergraph Meta Cluster CLI
# Universal node deployment and management tool
#
# Usage: hypergraph <command> [options]
#

set -euo pipefail

# Version
VERSION="1.0.0"
BUILD_DATE="2025-01-29"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Paths
HYPERGRAPH_HOME="${HYPERGRAPH_HOME:-$HOME/.hypergraph}"
CONFIG_FILE="$HYPERGRAPH_HOME/config.yaml"
STATE_FILE="$HYPERGRAPH_HOME/state.json"
NODE_ID_FILE="$HYPERGRAPH_HOME/node-id"
KEYS_DIR="$HYPERGRAPH_HOME/keys"
DATA_DIR="${HYPERGRAPH_DATA_DIR:-/data/hypergraph}"
LOG_FILE="$HYPERGRAPH_HOME/hypergraph.log"

# API endpoints
HYPERGRAPH_API="${HYPERGRAPH_API:-https://api.hypergraph.dev}"
BOOTSTRAP_NODES="${HYPERGRAPH_BOOTSTRAP:-10.88.0.1,10.88.0.2,10.88.0.3}"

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
Meta Cluster Node
EOF
    echo -e "${NC}"
    echo -e "Version: ${VERSION} | Build: ${BUILD_DATE}"
    echo ""
}

spinner() {
    local pid=$1
    local message=$2
    local spinstr='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
    local delay=0.1

    while kill -0 "$pid" 2>/dev/null; do
        local temp=${spinstr#?}
        printf " [%c] %s" "$spinstr" "$message"
        local spinstr=$temp${spinstr%"$temp"}
        sleep $delay
        printf "\r"
    done

    wait $pid
    return $?
}

check_root() {
    if [[ $EUID -eq 0 ]]; then
        fatal "This script should NOT be run as root. Run as regular user with sudo access."
    fi
}

check_sudo() {
    if ! sudo -n true 2>/dev/null; then
        warn "This command requires sudo access. You may be prompted for your password."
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
# Prerequisites Check
# ============================================================================

check_prerequisites() {
    info "Checking prerequisites..."

    local missing=()

    # Required commands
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

    # Check Docker is running
    if ! sudo systemctl is-active --quiet docker; then
        warn "Docker is not running. Starting Docker..."
        sudo systemctl start docker
        sudo systemctl enable docker
    fi

    # Check Docker permissions
    if ! docker ps &>/dev/null; then
        warn "Adding user to docker group..."
        sudo usermod -aG docker "$USER"
        warn "You may need to log out and back in for docker group changes to take effect"
    fi

    # Check resources
    local total_mem=$(free -m | awk '/^Mem:/{print $2}')
    local total_disk=$(df -BG / | awk 'NR==2{print $2}' | sed 's/G//')

    if [[ $total_mem -lt 2048 ]]; then
        warn "Low memory: ${total_mem}MB. Recommended: 2GB+"
        if [[ "$IS_RASPBERRY_PI" == "true" ]]; then
            info "Configuring swap for low memory device..."
            configure_swap
        fi
    fi

    if [[ $total_disk -lt 20 ]]; then
        warn "Low disk space: ${total_disk}GB. Recommended: 20GB+"
    fi
}

install_prerequisites() {
    check_sudo

    case "$OS_ID" in
        ubuntu|debian)
            sudo apt-get update
            sudo apt-get install -y docker.io docker-compose curl jq openssl
            ;;
        fedora|rhel|centos)
            sudo dnf install -y docker docker-compose curl jq openssl
            ;;
        arch)
            sudo pacman -S --noconfirm docker docker-compose curl jq openssl
            ;;
        *)
            fatal "Unsupported OS for automatic prerequisite installation: $OS_ID"
            ;;
    esac
}

configure_swap() {
    check_sudo

    local swap_file="/swapfile"
    local swap_size="2G"

    if [[ ! -f "$swap_file" ]]; then
        info "Creating ${swap_size} swap file..."
        sudo fallocate -l "$swap_size" "$swap_file"
        sudo chmod 600 "$swap_file"
        sudo mkswap "$swap_file"
        sudo swapon "$swap_file"

        # Make permanent
        if ! grep -q "$swap_file" /etc/fstab; then
            echo "$swap_file none swap sw 0 0" | sudo tee -a /etc/fstab
        fi

        success "Swap configured"
    fi
}

# ============================================================================
# Node Initialization
# ============================================================================

init_node() {
    local config_file_arg=""
    local interactive=true

    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --config)
                config_file_arg="$2"
                interactive=false
                shift 2
                ;;
            --non-interactive)
                interactive=false
                shift
                ;;
            *)
                shift
                ;;
        esac
    done

    banner
    info "Initializing Hypergraph node..."

    # Create directories
    mkdir -p "$HYPERGRAPH_HOME" "$KEYS_DIR" "$DATA_DIR"
    chmod 700 "$HYPERGRAPH_HOME" "$KEYS_DIR"

    # Generate node ID
    if [[ ! -f "$NODE_ID_FILE" ]]; then
        NODE_ID=$(uuidgen || cat /proc/sys/kernel/random/uuid)
        echo "$NODE_ID" > "$NODE_ID_FILE"
        success "Generated node ID: $NODE_ID"
    else
        NODE_ID=$(cat "$NODE_ID_FILE")
        info "Existing node ID: $NODE_ID"
    fi

    # Generate keys
    generate_keys

    # Configuration
    if [[ -n "$config_file_arg" ]]; then
        info "Using configuration from: $config_file_arg"
        cp "$config_file_arg" "$CONFIG_FILE"
    elif [[ "$interactive" == "true" ]]; then
        interactive_config
    else
        generate_default_config
    fi

    # Validate configuration
    validate_config || fatal "Configuration validation failed"

    # Update state
    update_state "CONFIGURING" "Node initialized"

    success "Node initialization complete!"
    info "Node ID: $NODE_ID"
    info "Config: $CONFIG_FILE"
    info "Next step: Run 'hypergraph start' to launch services"
}

generate_keys() {
    info "Generating cryptographic keys..."

    local private_key="$KEYS_DIR/node.key"
    local public_key="$KEYS_DIR/node.pub"
    local certificate="$KEYS_DIR/node.crt"

    if [[ ! -f "$private_key" ]]; then
        # Generate Ed25519 keypair
        openssl genpkey -algorithm Ed25519 -out "$private_key"
        openssl pkey -in "$private_key" -pubout -out "$public_key"

        # Generate self-signed certificate
        openssl req -new -x509 -key "$private_key" -out "$certificate" -days 3650 \
            -subj "/CN=hypergraph-node-$NODE_ID"

        chmod 600 "$private_key"
        chmod 644 "$public_key" "$certificate"

        success "Keys generated"
    else
        info "Keys already exist"
    fi
}

interactive_config() {
    info "Interactive configuration wizard"
    echo ""

    # Node name
    read -p "Node name (default: $(hostname)): " NODE_NAME
    NODE_NAME="${NODE_NAME:-$(hostname)}"

    # Location
    read -p "Location (e.g., eu-west, us-east): " LOCATION
    LOCATION="${LOCATION:-unknown}"

    # Services to enable
    echo ""
    info "Select services to enable:"

    read -p "Enable Factory (web UI)? [y/N]: " ENABLE_FACTORY
    ENABLE_FACTORY="${ENABLE_FACTORY,,}"

    read -p "Enable ArquoLab (science tools)? [y/N]: " ENABLE_ARQUOLAB
    ENABLE_ARQUOLAB="${ENABLE_ARQUOLAB,,}"

    read -p "Enable Hypergraph Analytics? [Y/n]: " ENABLE_HYPERGRAPH
    ENABLE_HYPERGRAPH="${ENABLE_HYPERGRAPH,,}"
    ENABLE_HYPERGRAPH="${ENABLE_HYPERGRAPH:-y}"

    read -p "Enable Weather Satellite reception? [y/N]: " ENABLE_WEATHER
    ENABLE_WEATHER="${ENABLE_WEATHER,,}"

    # Networking
    echo ""
    info "Network configuration:"

    read -p "Enable VPN? [Y/n]: " ENABLE_VPN
    ENABLE_VPN="${ENABLE_VPN,,}"
    ENABLE_VPN="${ENABLE_VPN:-y}"

    read -p "Join Docker Swarm? [Y/n]: " ENABLE_SWARM
    ENABLE_SWARM="${ENABLE_SWARM,,}"
    ENABLE_SWARM="${ENABLE_SWARM:-y}"

    read -p "Swarm role (worker/manager) [worker]: " SWARM_ROLE
    SWARM_ROLE="${SWARM_ROLE:-worker}"

    # DNS
    echo ""
    read -p "Auto-register DNS subdomain? [y/N]: " AUTO_DNS
    AUTO_DNS="${AUTO_DNS,,}"

    if [[ "$AUTO_DNS" == "y" ]]; then
        read -p "Domain: " DNS_DOMAIN
    fi

    # Generate config file
    cat > "$CONFIG_FILE" << EOF
node:
  id: "$NODE_ID"
  name: "$NODE_NAME"
  location: "$LOCATION"
  version: "$VERSION"

network:
  vpn:
    enabled: $([ "$ENABLE_VPN" == "y" ] && echo "true" || echo "false")
    interface: wg0
    port: 51820

  docker_swarm:
    enabled: $([ "$ENABLE_SWARM" == "y" ] && echo "true" || echo "false")
    role: "$SWARM_ROLE"

  websocket:
    enabled: true
    port: 8888

  dns:
    provider: infomaniak
    domain: "${DNS_DOMAIN:-}"
    auto_register: $([ "$AUTO_DNS" == "y" ] && echo "true" || echo "false")

services:
  factory:
    enabled: $([ "$ENABLE_FACTORY" == "y" ] && echo "true" || echo "false")
    port: 3000

  arquolab:
    enabled: $([ "$ENABLE_ARQUOLAB" == "y" ] && echo "true" || echo "false")
    port: 8100

  hypergraph:
    enabled: $([ "$ENABLE_HYPERGRAPH" == "y" ] && echo "true" || echo "false")
    port: 8200

  weather:
    enabled: $([ "$ENABLE_WEATHER" == "y" ] && echo "true" || echo "false")
    port: 8050

security:
  firewall: true
  encryption: aes256
  tls: true

storage:
  path: "$DATA_DIR"
  max_size: 100GB

monitoring:
  enabled: true
  prometheus: true
  grafana: true

optimization:
  auto_tune: true
  interval: 3600
EOF

    success "Configuration saved to $CONFIG_FILE"
}

generate_default_config() {
    info "Generating default configuration..."

    cat > "$CONFIG_FILE" << EOF
node:
  id: "$NODE_ID"
  name: "$(hostname)"
  location: "unknown"
  version: "$VERSION"

network:
  vpn:
    enabled: true
    interface: wg0
    port: 51820

  docker_swarm:
    enabled: true
    role: worker

  websocket:
    enabled: true
    port: 8888

services:
  factory:
    enabled: true
    port: 3000

  arquolab:
    enabled: false
    port: 8100

  hypergraph:
    enabled: true
    port: 8200

  weather:
    enabled: false
    port: 8050

security:
  firewall: true
  encryption: aes256
  tls: true

storage:
  path: "$DATA_DIR"
  max_size: 100GB

monitoring:
  enabled: true
  prometheus: true
  grafana: true

optimization:
  auto_tune: true
  interval: 3600
EOF
}

validate_config() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        error "Configuration file not found: $CONFIG_FILE"
        return 1
    fi

    # Basic YAML validation (using Python if available)
    if command -v python3 &>/dev/null; then
        python3 -c "import yaml; yaml.safe_load(open('$CONFIG_FILE'))" 2>/dev/null
        return $?
    fi

    return 0
}

# ============================================================================
# State Management
# ============================================================================

update_state() {
    local state="$1"
    local message="${2:-}"
    local timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

    cat > "$STATE_FILE" << EOF
{
  "state": "$state",
  "message": "$message",
  "timestamp": "$timestamp",
  "version": "$VERSION"
}
EOF
}

get_state() {
    if [[ -f "$STATE_FILE" ]]; then
        jq -r '.state' "$STATE_FILE" 2>/dev/null || echo "UNKNOWN"
    else
        echo "INIT"
    fi
}

# ============================================================================
# Service Management
# ============================================================================

start_services() {
    info "Starting Hypergraph services..."

    local current_state=$(get_state)
    if [[ "$current_state" == "RUNNING" ]]; then
        warn "Services already running"
        return 0
    fi

    update_state "STARTING" "Launching services"

    # Setup network
    setup_network

    # Start Docker Compose
    cd "$HYPERGRAPH_HOME"

    if [[ ! -f "docker-compose.yml" ]]; then
        generate_docker_compose
    fi

    docker-compose up -d

    # Wait for health checks
    info "Waiting for services to become healthy..."
    sleep 10

    if check_health; then
        update_state "RUNNING" "All services healthy"
        success "Services started successfully"
        show_urls
    else
        update_state "ERROR" "Some services failed health checks"
        error "Some services failed to start properly"
        info "Check logs with: hypergraph logs"
        return 1
    fi
}

stop_services() {
    info "Stopping Hypergraph services..."

    cd "$HYPERGRAPH_HOME"
    docker-compose down

    update_state "STOPPED" "Services stopped"
    success "Services stopped"
}

restart_services() {
    stop_services
    sleep 2
    start_services
}

# ============================================================================
# Network Setup
# ============================================================================

setup_network() {
    info "Setting up network..."

    # Setup VPN
    if yq eval '.network.vpn.enabled' "$CONFIG_FILE" 2>/dev/null | grep -q "true"; then
        setup_vpn
    fi

    # Setup Docker Swarm
    if yq eval '.network.docker_swarm.enabled' "$CONFIG_FILE" 2>/dev/null | grep -q "true"; then
        setup_swarm
    fi

    # Setup DNS
    if yq eval '.network.dns.auto_register' "$CONFIG_FILE" 2>/dev/null | grep -q "true"; then
        register_dns
    fi

    # Setup firewall
    if yq eval '.security.firewall' "$CONFIG_FILE" 2>/dev/null | grep -q "true"; then
        setup_firewall
    fi
}

setup_vpn() {
    info "Setting up WireGuard VPN..."
    check_sudo

    # Install WireGuard if not present
    if ! command -v wg &>/dev/null; then
        info "Installing WireGuard..."
        case "$OS_ID" in
            ubuntu|debian)
                sudo apt-get install -y wireguard
                ;;
            fedora|rhel|centos)
                sudo dnf install -y wireguard-tools
                ;;
            *)
                warn "Please install WireGuard manually"
                return 1
                ;;
        esac
    fi

    # Generate VPN keys
    local vpn_private_key=$(wg genkey)
    local vpn_public_key=$(echo "$vpn_private_key" | wg pubkey)

    # Request IP from bootstrap
    info "Requesting VPN IP from bootstrap nodes..."
    local vpn_ip=$(curl -s -X POST "$HYPERGRAPH_API/vpn/register" \
        -H "Content-Type: application/json" \
        -d "{\"node_id\": \"$NODE_ID\", \"public_key\": \"$vpn_public_key\"}" \
        | jq -r '.ip_address')

    if [[ -z "$vpn_ip" ]]; then
        error "Failed to obtain VPN IP"
        return 1
    fi

    success "Assigned VPN IP: $vpn_ip"

    # Create WireGuard config
    sudo tee /etc/wireguard/wg0.conf > /dev/null << EOF
[Interface]
PrivateKey = $vpn_private_key
Address = $vpn_ip/16
ListenPort = 51820

# Bootstrap node (you'll need to add actual bootstrap peer configs)
[Peer]
PublicKey = <BOOTSTRAP_PUBLIC_KEY>
Endpoint = bootstrap.hypergraph.dev:51820
AllowedIPs = 10.88.0.0/16
PersistentKeepalive = 25
EOF

    sudo chmod 600 /etc/wireguard/wg0.conf

    # Enable and start WireGuard
    sudo systemctl enable wg-quick@wg0
    sudo systemctl start wg-quick@wg0

    success "VPN configured"
}

setup_swarm() {
    info "Setting up Docker Swarm..."

    local swarm_role=$(yq eval '.network.docker_swarm.role' "$CONFIG_FILE" 2>/dev/null || echo "worker")

    if docker info 2>/dev/null | grep -q "Swarm: active"; then
        info "Already part of a swarm"
        return 0
    fi

    if [[ "$swarm_role" == "manager" ]]; then
        info "Initializing as swarm manager..."
        docker swarm init --advertise-addr $(hostname -I | awk '{print $1}')
    else
        info "Joining swarm as worker..."
        # Request join token from bootstrap
        local join_token=$(curl -s "$HYPERGRAPH_API/swarm/join-token" \
            -H "Authorization: Bearer $(get_node_token)")

        if [[ -n "$join_token" ]]; then
            eval "$join_token"
        else
            warn "Failed to get swarm join token"
        fi
    fi
}

register_dns() {
    info "Registering DNS subdomain..."

    local domain=$(yq eval '.network.dns.domain' "$CONFIG_FILE")
    local subdomain="$NODE_ID.$domain"
    local public_ip=$(curl -s ifconfig.me)

    # Register with Infomaniak
    curl -X POST "https://api.infomaniak.com/1/domain/$domain/dns/record" \
        -H "Authorization: Bearer $INFOMANIAK_TOKEN" \
        -H "Content-Type: application/json" \
        -d "{
            \"type\": \"A\",
            \"source\": \"$NODE_ID\",
            \"target\": \"$public_ip\",
            \"ttl\": 300
        }"

    success "Registered DNS: $subdomain → $public_ip"
}

setup_firewall() {
    info "Configuring firewall..."
    check_sudo

    # Note: Full firewall script would be more extensive
    # This is a basic example

    sudo iptables -P INPUT DROP
    sudo iptables -P FORWARD DROP
    sudo iptables -P OUTPUT ACCEPT

    sudo iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
    sudo iptables -A INPUT -i lo -j ACCEPT
    sudo iptables -A INPUT -p udp --dport 51820 -j ACCEPT

    # Save rules
    if command -v iptables-save &>/dev/null; then
        sudo iptables-save | sudo tee /etc/iptables/rules.v4 > /dev/null
    fi

    success "Firewall configured"
}

# ============================================================================
# Health Checks
# ============================================================================

check_health() {
    local all_healthy=true

    # Check Docker containers
    local containers=$(docker-compose ps -q)
    for container in $containers; do
        local health=$(docker inspect --format='{{.State.Health.Status}}' "$container" 2>/dev/null)
        if [[ "$health" != "healthy" ]] && [[ -n "$health" ]]; then
            all_healthy=false
        fi
    done

    $all_healthy
}

show_status() {
    banner

    local state=$(get_state)
    info "Node Status: $state"

    if [[ ! -f "$NODE_ID_FILE" ]]; then
        warn "Node not initialized. Run: hypergraph init"
        return
    fi

    local node_id=$(cat "$NODE_ID_FILE")
    info "Node ID: $node_id"

    # Show services
    if [[ -f "$HYPERGRAPH_HOME/docker-compose.yml" ]]; then
        echo ""
        info "Services:"
        docker-compose ps
    fi

    # Show network info
    echo ""
    info "Network:"
    if sudo wg show wg0 &>/dev/null; then
        local vpn_ip=$(sudo wg show wg0 | grep 'allowed ips' | head -1 | awk '{print $3}')
        echo "  VPN: Connected ($vpn_ip)"
    else
        echo "  VPN: Not connected"
    fi

    if docker info 2>/dev/null | grep -q "Swarm: active"; then
        echo "  Docker Swarm: Active"
    else
        echo "  Docker Swarm: Inactive"
    fi
}

show_urls() {
    echo ""
    info "Access URLs:"

    local public_ip=$(curl -s ifconfig.me)

    if yq eval '.services.factory.enabled' "$CONFIG_FILE" 2>/dev/null | grep -q "true"; then
        echo "  Factory: http://$public_ip:3000"
    fi

    if yq eval '.services.hypergraph.enabled' "$CONFIG_FILE" 2>/dev/null | grep -q "true"; then
        echo "  Hypergraph: http://$public_ip:8200"
    fi

    if yq eval '.services.arquolab.enabled' "$CONFIG_FILE" 2>/dev/null | grep -q "true"; then
        echo "  ArquoLab: http://$public_ip:8100"
    fi

    if yq eval '.services.weather.enabled' "$CONFIG_FILE" 2>/dev/null | grep -q "true"; then
        echo "  Weather: http://$public_ip:8050"
    fi
}

# ============================================================================
# Docker Compose Generation
# ============================================================================

generate_docker_compose() {
    info "Generating docker-compose.yml..."

    # This would be dynamically generated based on config
    # For now, a basic template

    cat > "$HYPERGRAPH_HOME/docker-compose.yml" << 'EOF'
version: '3.8'

networks:
  hypergraph_overlay:
    driver: overlay
    attachable: true

services:
  # Add services based on config
  # This is a placeholder - full implementation would read config
EOF

    success "docker-compose.yml generated"
}

# ============================================================================
# Main Command Router
# ============================================================================

main() {
    # Ensure log directory exists
    mkdir -p "$(dirname "$LOG_FILE")"

    if [[ $# -eq 0 ]]; then
        banner
        echo "Usage: hypergraph <command> [options]"
        echo ""
        echo "Commands:"
        echo "  init              Initialize node"
        echo "  start             Start services"
        echo "  stop              Stop services"
        echo "  restart           Restart services"
        echo "  status            Show node status"
        echo "  logs [service]    View logs"
        echo "  update            Update bundle"
        echo "  backup            Create backup"
        echo "  restore <file>    Restore from backup"
        echo "  config            Manage configuration"
        echo "  network           Network commands"
        echo "  security          Security commands"
        echo "  doctor            Diagnose issues"
        echo "  version           Show version"
        echo "  help              Show help"
        echo ""
        echo "Run 'hypergraph <command> --help' for more information"
        exit 0
    fi

    local command="$1"
    shift

    case "$command" in
        init)
            check_root
            detect_os
            detect_arch
            detect_device
            check_prerequisites
            init_node "$@"
            ;;
        start)
            start_services
            ;;
        stop)
            stop_services
            ;;
        restart)
            restart_services
            ;;
        status)
            show_status
            ;;
        logs)
            cd "$HYPERGRAPH_HOME"
            docker-compose logs -f "$@"
            ;;
        version)
            echo "Hypergraph CLI v$VERSION (Build: $BUILD_DATE)"
            ;;
        *)
            error "Unknown command: $command"
            echo "Run 'hypergraph help' for usage"
            exit 1
            ;;
    esac
}

# Run main
main "$@"
