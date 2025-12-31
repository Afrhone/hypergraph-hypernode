# Hypergraph Hypernode - Integration Directive

**Version**: 2.0.0
**Date**: 2025-01-31
**Status**: Production Ready

---

## Executive Summary

This directive provides complete instructions for deploying, configuring, and integrating the Hypergraph Hypernode bundle as an independent, open-source repository. The bundle enables automated deployment of authenticated hypernodes that join the Hypergraph Meta Cluster network through factory handshake and VPN mesh integration.

**Key Features**:
- ✅ One-command automated setup
- ✅ Factory Ed25519 handshake authentication
- ✅ Hypergraph metacluster registration
- ✅ WireGuard VPN mesh networking
- ✅ Fabrik role and tribe-based gating
- ✅ Public HTTPS endpoints with automatic DNS
- ✅ Multi-architecture support (x86_64, ARM64, Raspberry Pi)
- ✅ Complete documentation and technical guides

---

## Table of Contents

1. [Quick Deployment](#quick-deployment)
2. [Factory Integration](#factory-integration)
3. [Hypergraph Registration](#hypergraph-registration)
4. [Public Endpoint Configuration](#public-endpoint-configuration)
5. [Fabrik Gating Setup](#fabrik-gating-setup)
6. [Repository Release Process](#repository-release-process)
7. [Operational Procedures](#operational-procedures)
8. [Troubleshooting Matrix](#troubleshooting-matrix)

---

## Quick Deployment

### Prerequisites Checklist

- [ ] Linux server (Ubuntu 22.04+, Debian 11+, Fedora 39+, or Raspberry Pi OS)
- [ ] Minimum 2GB RAM (4GB+ recommended)
- [ ] Minimum 20GB disk space (100GB+ recommended)
- [ ] Root or sudo access
- [ ] Public IP address or NAT traversal configured
- [ ] Open firewall ports: 443/TCP (HTTPS), 51820/UDP (WireGuard)

### One-Command Deployment

```bash
# Download and run installer
curl -fsSL https://hypergraph.dev/install.sh | bash

# Or manual setup
git clone https://github.com/your-org/hypergraph-hypernode.git
cd hypergraph-hypernode
./hypernode_bundle/setup-hypernode.sh
```

### Deployment Flow

```
1. System Detection
   ↓
2. Dependency Installation (Docker, WireGuard, etc.)
   ↓
3. Node Identity Generation (UUID + Ed25519 keys)
   ↓
4. Factory Registration & Certificate Issuance
   ↓
5. WireGuard VPN Configuration
   ↓
6. Docker Swarm Setup (optional)
   ↓
7. Hypergraph Metacluster Join
   ↓
8. Service Deployment
   ↓
9. Health Verification
   ↓
10. COMPLETE ✓
```

**Expected Duration**: 5-10 minutes on a modern server

---

## Factory Integration

### Authentication Protocol

The Factory acts as the central certificate authority for the Hypergraph network. All nodes must authenticate via Ed25519 signature-based handshake.

**Step 1: Generate Node Identity**

```bash
# Automatically done by setup script
NODE_ID=$(uuidgen)
openssl genpkey -algorithm Ed25519 -out ~/.hypergraph/keys/node.key
openssl pkey -in ~/.hypergraph/keys/node.key -pubout -out ~/.hypergraph/keys/node.pub
```

**Step 2: Registration Request**

```bash
# Construct payload
PAYLOAD=$(cat <<EOF
{
  "nodeId": "$NODE_ID",
  "publicKey": "$(cat ~/.hypergraph/keys/node.pub | grep -v 'PUBLIC KEY' | tr -d '\n')",
  "capabilities": ["storage", "compute"],
  "location": "eu-west-1",
  "timestamp": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF
)

# Sign payload
SIGNATURE=$(echo -n "$PAYLOAD" | openssl dgst -sha256 -sign ~/.hypergraph/keys/node.key | base64 -w0)

# Send registration
curl -X POST https://factory.hypergraph.dev/api/factory/register \
  -H "Content-Type: application/json" \
  -H "X-Signature: $SIGNATURE" \
  -d "$PAYLOAD"
```

**Step 3: Certificate Storage**

Factory responds with:
- **X.509 Certificate**: Stored in `~/.hypergraph/certs/factory-cert.pem`
- **VPN Address**: Assigned IP in 10.88.0.0/16 range
- **Bootstrap Peers**: List of initial peer IPs
- **JWT Token**: For API authentication

**Verification**:

```bash
# Verify certificate
openssl x509 -in ~/.hypergraph/certs/factory-cert.pem -text -noout

# Check VPN address assignment
cat ~/.hypergraph/vpn-address
```

### Factory API Endpoints

```
POST   /api/factory/register       # Initial registration
GET    /api/factory/status         # Check registration status
POST   /api/factory/renew          # Renew certificate (before expiry)
GET    /api/peer/{ip}/pubkey       # Get peer WireGuard public key
POST   /api/factory/capabilities   # Update node capabilities
```

---

## Hypergraph Registration

### Metacluster Join Protocol

After Factory authentication, nodes join the Hypergraph metacluster for consensus participation.

**Join Request**:

```bash
# Read Factory-issued certificate
CERT=$(cat ~/.hypergraph/certs/factory-cert.pem | base64 -w0)

# Prepare join payload
PAYLOAD=$(cat <<EOF
{
  "nodeId": "$NODE_ID",
  "certificate": "$CERT",
  "capabilities": ["storage", "compute"],
  "signature": "$(echo -n "$NODE_ID" | openssl dgst -sha256 -sign ~/.hypergraph/keys/node.key | base64 -w0)"
}
EOF
)

# Send join request
curl -X POST https://factory.hypergraph.dev/api/hypergraph/join \
  -H "Authorization: Bearer $(cat ~/.hypergraph/factory-token.txt)" \
  -H "Content-Type: application/json" \
  -d "$PAYLOAD"
```

**Response**:

```json
{
  "success": true,
  "peers": [
    {"nodeId": "peer-1", "vpnAddress": "10.88.0.1", "reputation": 98},
    {"nodeId": "peer-2", "vpnAddress": "10.88.0.2", "reputation": 95}
  ],
  "consensusRules": {
    "minPeers": 3,
    "quorumThreshold": 0.67,
    "voteTimeout": 30
  },
  "tribe": "default"
}
```

### Consensus Participation

Hypernodes participate in Byzantine Fault Tolerant (BFT) consensus for:
- Peer admission/eviction
- Network policy changes
- Resource allocation decisions
- Consent-gated operations

**Voting**:

```python
# Example: Vote on peer admission
def vote_on_proposal(proposal_id, vote_decision):
    vote = {
        "proposalId": proposal_id,
        "vote": vote_decision,  # "approve" or "reject"
        "voterId": NODE_ID,
        "timestamp": datetime.utcnow().isoformat(),
        "signature": sign_message(...)
    }

    # Broadcast to peers via DHT
    dht.put(f"vote:{proposal_id}:{NODE_ID}", vote)

    # Also send via API
    requests.post(
        "https://factory.hypergraph.dev/api/hypergraph/vote",
        json=vote,
        headers={"Authorization": f"Bearer {token}"}
    )
```

---

## Public Endpoint Configuration

### DNS Registration

**Automatic Registration** (via Infomaniak DNS API):

```bash
# Set API token
export INFOMANIAK_TOKEN="your-api-token"

# Auto-register during setup
# Format: <node-id>.hypergraph.dev → <public-ip>
```

**Manual Registration**:

```bash
# Get public IP
PUBLIC_IP=$(curl -s ifconfig.me)

# Register A record
curl -X POST "https://api.infomaniak.com/1/domain/hypergraph.dev/dns/record" \
  -H "Authorization: Bearer $INFOMANIAK_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "type": "A",
    "source": "'$NODE_ID'",
    "target": "'$PUBLIC_IP'",
    "ttl": 300
  }'
```

### TLS Configuration

**Let's Encrypt (Production)**:

```nginx
# Nginx config: /etc/nginx/sites-available/hypergraph
server {
    listen 443 ssl http2;
    server_name NODE_ID.hypergraph.dev;

    ssl_certificate /etc/letsencrypt/live/NODE_ID.hypergraph.dev/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/NODE_ID.hypergraph.dev/privkey.pem;

    # Strong TLS settings
    ssl_protocols TLSv1.3;
    ssl_ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256;
    ssl_prefer_server_ciphers off;

    location /api {
        proxy_pass http://api-gateway:8000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

**Certbot Setup**:

```bash
# Install certbot
sudo apt-get install -y certbot python3-certbot-nginx

# Obtain certificate
sudo certbot --nginx -d $NODE_ID.hypergraph.dev --email admin@hypergraph.dev --agree-tos --non-interactive

# Auto-renewal (cron)
echo "0 0,12 * * * root certbot renew --quiet" | sudo tee -a /etc/crontab
```

### Endpoint Mapping

```
https://NODE_ID.hypergraph.dev
  ├── /                           → Webapp (port 3000)
  ├── /api                        → API Gateway (port 8000)
  │   ├── /api/auth/*             → Authentication
  │   ├── /api/v1/hypergraph/*    → Hypergraph Lab
  │   ├── /api/v1/semantic/*      → Semantic Lab
  │   └── /api/ledger/*           → Ledger Bridge
  ├── /storage                    → Storage Hub (port 5088)
  ├── /ws                         → WebSocket (real-time updates)
  └── /metrics                    → Prometheus (internal only)
```

---

## Fabrik Gating Setup

### Role Definition

Create `~/.hypergraph/config/roles.yaml`:

```yaml
roles:
  admin:
    description: "Full administrative access"
    permissions:
      - "*:*"

  operator:
    description: "Operational management"
    inherits: ["user"]
    permissions:
      - "service:*"
      - "node:status"
      - "node:restart"

  builder:
    description: "Build and deployment"
    inherits: ["user"]
    permissions:
      - "image:build"
      - "image:deploy"
      - "deploy:staging"

  user:
    description: "Standard user access"
    inherits: ["guest"]
    permissions:
      - "api:read"
      - "api:write"
      - "storage:read"
      - "storage:write"

  guest:
    description: "Read-only public access"
    permissions:
      - "api:read"
      - "public:*"
```

### Tribe Configuration

Create `~/.hypergraph/config/tribes.yaml`:

```yaml
tribes:
  - name: "core"
    description: "Core infrastructure team"
    roles: ["admin", "operator"]
    gates:
      - "hypergraph:write"
      - "factory:admin"
      - "consensus:vote"
    members:
      - nodeId: "admin-node-uuid"
        role: "admin"

  - name: "builders"
    description: "Build and deployment team"
    roles: ["builder", "user"]
    gates:
      - "image:build"
      - "deploy:staging"
    members:
      - nodeId: "builder-node-uuid"
        role: "builder"

  - name: "public"
    description: "Public access (open membership)"
    roles: ["guest", "user"]
    gates:
      - "api:read"
      - "storage:read"
    members: []  # Open to all authenticated users
```

### Gate Implementation

Create `~/.hypergraph/config/gates.yaml`:

```yaml
gates:
  - id: "hypergraph:write"
    description: "Write operations to hypergraph"
    requireAuth: true
    allowedRoles: ["admin", "operator"]
    allowedTribes: ["core"]
    requireConsent: true
    consentConfig:
      minPeers: 2
      timeout: 300
      quorum: 0.67
    rateLimit:
      requests: 10
      window: 60
    audit: true

  - id: "factory:admin"
    description: "Factory administration"
    requireAuth: true
    allowedRoles: ["admin"]
    allowedTribes: ["core"]
    requireHardwareAuth: true  # YubiKey required
    audit: true

  - id: "api:read"
    description: "Read API access"
    requireAuth: false  # Public
    rateLimit:
      requests: 100
      window: 60
    audit: false

  - id: "image:build"
    description: "Build container images"
    requireAuth: true
    allowedRoles: ["admin", "builder"]
    allowedTribes: ["core", "builders"]
    requireConsent: true
    consentConfig:
      minPeers: 1
      timeout: 600
    audit: true
```

### Consent Gating Example

**Request with Consent Token**:

```bash
# Hypergraph Lab differentiate (requires consent)
curl -X POST https://node.hypergraph.dev/api/v1/hypergraph-lab/differentiate \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "input": "text to analyze",
    "consent": {
      "token": "lab-epoch-001",
      "peers": [
        {
          "nodeId": "peer-a-uuid",
          "signature": "peer-a-ed25519-signature"
        },
        {
          "nodeId": "peer-b-uuid",
          "signature": "peer-b-ed25519-signature"
        }
      ],
      "threshold": 2,
      "authority": {
        "name": "admin",
        "signature": "authority-signature"
      }
    }
  }'
```

---

## Repository Release Process

### Step 1: Package the Bundle

```bash
# Run packaging script
./scripts/package-hypernode-bundle.sh \
  --version 2.0.0 \
  --include-docs \
  --tarball \
  --output ./release
```

**Output**:
```
./release/
└── hypergraph-hypernode-2.0.0/
    ├── cli/
    │   └── hypergraph-cli.sh
    ├── configs/
    │   ├── factory_app/
    │   ├── wireguard/
    │   └── nginx/
    ├── deploy/
    │   └── docker-compose.hypergraph.yml
    ├── docs/
    │   ├── exosys-k-factory-app-integration-directive.md
    │   └── AUTHENTICATION_SETUP.md
    ├── hypernode_bundle/
    │   ├── README.md
    │   ├── TECHNICAL_GUIDE.md
    │   ├── INTEGRATION_DIRECTIVE.md
    │   ├── setup-hypernode.sh
    │   └── config.env
    ├── scripts/
    │   ├── generate_factory_keypair.sh
    │   └── package-hypernode-bundle.sh
    ├── .env.example
    ├── README.md
    ├── QUICKSTART.md
    ├── CHANGELOG.md
    ├── LICENSE
    └── install.sh
```

### Step 2: Initialize Git Repository

```bash
cd ./release/hypergraph-hypernode-2.0.0

# Initialize
git init
git add .
git commit -m "Initial release v2.0.0"

# Create tag
git tag -a v2.0.0 -m "Release 2.0.0 - Automated Factory Integration"
```

### Step 3: Create GitHub Repository

```bash
# Create repository on GitHub
gh repo create your-org/hypergraph-hypernode \
  --public \
  --description "Autonomous hypernode deployment for Hypergraph Meta Cluster" \
  --homepage "https://docs.hypergraph.dev"

# Push to GitHub
git remote add origin https://github.com/your-org/hypergraph-hypernode.git
git branch -M main
git push -u origin main
git push --tags
```

### Step 4: Create GitHub Release

```bash
# Create release with tarball
gh release create v2.0.0 \
  --title "Hypergraph Hypernode v2.0.0" \
  --notes "$(cat CHANGELOG.md)" \
  ../hypergraph-hypernode-2.0.0.tar.gz \
  ../hypergraph-hypernode-2.0.0.tar.gz.sha256
```

### Step 5: Update Installation Script URL

**Create `install.sh` redirect**:

```bash
# Host at https://hypergraph.dev/install.sh
#!/bin/bash
LATEST_VERSION="2.0.0"
DOWNLOAD_URL="https://github.com/your-org/hypergraph-hypernode/releases/download/v${LATEST_VERSION}/hypergraph-hypernode-${LATEST_VERSION}.tar.gz"

curl -fsSL "$DOWNLOAD_URL" | tar -xz
cd "hypergraph-hypernode-${LATEST_VERSION}"
./install.sh "$@"
```

---

## Operational Procedures

### Daily Operations

**Monitor Node Status**:

```bash
# Check node health
./cli/hypergraph-cli.sh status

# View service logs
./cli/hypergraph-cli.sh logs api-gateway --follow

# Check peer connections
./cli/hypergraph-cli.sh network peers
```

**Backup Configuration**:

```bash
# Create backup
./cli/hypergraph-cli.sh backup

# Backup includes:
# - Node identity and keys
# - Configuration files
# - Certificate and tokens
```

### Weekly Maintenance

**Security Audit**:

```bash
# Run security audit
./cli/hypergraph-cli.sh security audit

# Check for:
# - Certificate expiry
# - Weak configurations
# - Unauthorized access attempts
# - Peer reputation anomalies
```

**Performance Optimization**:

```bash
# Auto-tune based on hardware
./cli/hypergraph-cli.sh optimize

# Optimizes:
# - Docker resource limits
# - Network buffer sizes
# - Cache configurations
# - Database indexes
```

### Monthly Tasks

**Certificate Renewal**:

```bash
# Check certificate expiry
openssl x509 -in ~/.hypergraph/certs/factory-cert.pem -enddate -noout

# Renew if < 30 days
./cli/hypergraph-cli.sh factory renew
```

**Key Rotation** (every 90 days):

```bash
# Rotate node keys
./cli/hypergraph-cli.sh security rotate-keys

# Automatically:
# 1. Generates new Ed25519 keypair
# 2. Re-registers with Factory
# 3. Announces key change to peers
# 4. Waits for peer acknowledgments (24h grace period)
# 5. Deactivates old key
```

**Update Bundle**:

```bash
# Check for updates
./cli/hypergraph-cli.sh update --check

# Update to latest version
./cli/hypergraph-cli.sh update
```

---

## Troubleshooting Matrix

### Factory Registration Failures

| Symptom | Cause | Solution |
|---------|-------|----------|
| "Connection refused" | Factory unreachable | Check network, firewall, DNS resolution |
| "Invalid signature" | Key mismatch | Regenerate keys: `hypergraph security rotate-keys` |
| "Replay attack detected" | Clock skew | Sync system time: `ntpdate pool.ntp.org` |
| "Rate limit exceeded" | Too many requests | Wait 60 seconds, retry |
| "Certificate expired" | Old certificate | Renew: `hypergraph factory renew` |

### VPN Connection Issues

| Symptom | Cause | Solution |
|---------|-------|----------|
| "wg0: not found" | WireGuard not installed | Install: `apt-get install wireguard` |
| "Permission denied" | Non-root user | Run with sudo: `sudo wg show` |
| "No peer connectivity" | Firewall blocking UDP/51820 | Open port: `ufw allow 51820/udp` |
| "Handshake timeout" | NAT traversal failure | Configure port forwarding on router |

### Service Deployment Problems

| Symptom | Cause | Solution |
|---------|-------|----------|
| "docker: not found" | Docker not installed | Install: `curl -fsSL https://get.docker.com \| bash` |
| "Permission denied (docker)" | User not in docker group | Add user: `usermod -aG docker $USER` |
| "Network overlay not found" | Network not created | Create: `docker network create hypergraph_overlay` |
| "Service unhealthy" | Health check failing | Check logs: `docker logs <container>` |
| "Out of memory" | Insufficient RAM | Increase RAM or enable swap |

### API Authentication Errors

| Symptom | Cause | Solution |
|---------|-------|----------|
| "401 Unauthorized" | Missing/invalid token | Re-login: `curl /api/auth/login` |
| "403 Forbidden" | Insufficient permissions | Check role assignment |
| "Consent required" | Missing consent token | Obtain peer approvals |
| "Rate limit exceeded" | Too many requests | Wait or upgrade role |

---

## Success Metrics

### Deployment Success Criteria

- ✅ Factory registration completes in < 30 seconds
- ✅ VPN connection established with all bootstrap peers
- ✅ All services healthy within 2 minutes
- ✅ Public HTTPS endpoint accessible
- ✅ Consensus participation active
- ✅ Prometheus metrics exporting

### Performance Benchmarks

- **API Response Time**: < 100ms (p95)
- **VPN Latency**: < 50ms to peers
- **Consensus Vote Time**: < 10 seconds
- **Service Uptime**: > 99.9%
- **Certificate Renewal**: Automatic, zero downtime

---

## Support & Contact

**Documentation**: https://docs.hypergraph.dev
**Issues**: https://github.com/your-org/hypergraph-hypernode/issues
**Discord**: https://discord.gg/hypergraph
**Email**: support@hypergraph.dev

---

**End of Integration Directive**

**This hypernode bundle is production-ready and open for deployment.**
