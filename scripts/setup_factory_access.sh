#!/bin/bash

# This script automates the setup of a dedicated 'factory' user and group on
# eliosys-rhiz, granting it secure access to the Hypergraph project, and
# configures the WireGuard peer for the factory VM.

set -e

# --- Configuration ---
FACTORY_USER="factory"
FACTORY_GROUP="factory"
HYPERGRAPH_DIR="/home/kobalts71-n--1/hypergraph_meta_cluster_bundle"
FACTORY_SSH_KEY_PATH="/home/kobalts71-n--1/factory_ssh_key"
WIREGUARD_CONFIG_PATH="/etc/wireguard/wg0.conf"
FACTORY_VM_WIREGUARD_PUBLIC_KEY="teK8rX7FxxaaqRImz9/H/1H7OWGmcJvl00WK8hjLIBc="

# --- 1. Create User and Group ---
echo ">>> Creating user and group..."
if ! getent group "$FACTORY_GROUP" >/dev/null; then
    groupadd "$FACTORY_GROUP"
fi

if ! id -u "$FACTORY_USER" >/dev/null 2>&1; then
    useradd -r -g "$FACTORY_GROUP" -s /bin/bash -d "/home/$FACTORY_USER" "$FACTORY_USER"
    mkhomedir_helper "$FACTORY_USER"
fi

# --- 2. Set Up SSH Access ---
echo ">>> Setting up SSH access..."
if [ ! -f "$FACTORY_SSH_KEY_PATH" ]; then
    ssh-keygen -t ed25519 -f "$FACTORY_SSH_KEY_PATH" -N "" -C "$FACTORY_USER@eliosys-rhiz"
fi

mkdir -p "/home/$FACTORY_USER/.ssh"
cat "$FACTORY_SSH_KEY_PATH.pub" >> "/home/$FACTORY_USER/.ssh/authorized_keys"
chown -R "$FACTORY_USER:$FACTORY_GROUP" "/home/$FACTORY_USER/.ssh"
chmod 700 "/home/$FACTORY_USER/.ssh"
chmod 600 "/home/$FACTORY_USER/.ssh/authorized_keys"

# --- 3. Configure File Permissions ---
echo ">>> Configuring file permissions..."
setfacl -R -m "user:$FACTORY_USER:rwx" "$HYPERGRAPH_DIR"
setfacl -R -d -m "user:$FACTORY_USER:rwx" "$HYPERGRAPH_DIR"

# --- 4. Configure WireGuard Peer ---
echo ">>> Configuring WireGuard peer..."
PRESHARED_KEY=$(wg genpsk)

if ! grep -q "\[Peer\] # factory-vm" "$WIREGUARD_CONFIG_PATH"; then
    echo "
[Peer] # factory-vm
PublicKey = $FACTORY_VM_WIREGUARD_PUBLIC_KEY
PresharedKey = $PRESHARED_KEY
AllowedIPs = 10.8.0.1/32, 10.44.0.20/32
" >> "$WIREGUARD_CONFIG_PATH"
fi

# --- 5. Display Results ---
echo ">>> Setup complete!"
echo "Factory user '$FACTORY_USER' created and configured."
echo "SSH private key for the factory VM is located at: $FACTORY_SSH_KEY_PATH"
echo "Preshared key for the factory VM WireGuard peer: $PRESHARED_KEY"
echo "Please update the factory VM's WireGuard configuration with this preshared key."
echo "Restart the WireGuard service on eliosys-rhiz to apply the changes: sudo wg-quick down wg0 && sudo wg-quick up wg0"