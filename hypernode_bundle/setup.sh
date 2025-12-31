#!/bin/bash
set -euo pipefail

# Load configuration
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
CONFIG_FILE="$SCRIPT_DIR/config.env"

if [ -f "$CONFIG_FILE" ]; then
    source "$CONFIG_FILE"
else
    echo "Error: config.env not found."
    exit 1
fi

echo "=== Hypernode Setup: Factau-Rhiz ==="
echo "Node: $(hostname)"
echo "Date: $(date)"

# Function to check if a command exists
check_cmd() {
    if ! command -v "$1" &> /dev/null;
 then
        echo "Error: $1 is required but not installed."
        exit 1
    fi
}

check_cmd virsh
check_cmd virt-install

# ==============================================================================
# 1. Network Configuration
# ==============================================================================
echo "--- Configuring Networks ---"

# Network 1: niurk-umowt (NAT/Bridge)
cat > "$SCRIPT_DIR/$NETWORK_XML" <<EOF
<network>
  <name>${NETWORK_NAME}</name>
  <bridge name='${BRIDGE_NAME}' stp='on' delay='0'/>
  <domain name='${NETWORK_NAME}'/>
  <forward mode='nat'/>
  <ip address='${NETWORK_GATEWAY}' netmask='255.255.255.0'>
    <dhcp>
      <range start='192.168.122.2' end='192.168.122.254'/>
    </dhcp>
  </ip>
</network>
EOF

if virsh net-info "$NETWORK_NAME" &>/dev/null; then
    echo "Network $NETWORK_NAME already exists. Skipping definition."
else
    virsh net-define "$SCRIPT_DIR/$NETWORK_XML"
    virsh net-autostart "$NETWORK_NAME"
    virsh net-start "$NETWORK_NAME"
    echo "Network $NETWORK_NAME defined and started."
fi

# Network 2: WireGuard Route (niurk-sozvsl)
cat > "$SCRIPT_DIR/$WG_NETWORK_XML" <<EOF
<network>
  <name>${WG_NETWORK_NAME}</name>
  <forward mode='route' dev='${WG_INTERFACE}'/>
  <ip address='10.99.0.1' netmask='255.255.255.0'/>
</network>
EOF

if virsh net-info "$WG_NETWORK_NAME" &>/dev/null; then
    echo "Network $WG_NETWORK_NAME already exists. Skipping definition."
else
    virsh net-define "$SCRIPT_DIR/$WG_NETWORK_XML"
    virsh net-autostart "$WG_NETWORK_NAME"
    virsh net-start "$WG_NETWORK_NAME"
    echo "Network $WG_NETWORK_NAME defined and started."
fi

# ==============================================================================
# 2. Storage Pools
# ==============================================================================
echo "--- Configuring Storage Pools ---"

# Local Directory Pool
mkdir -p "$STORAGE_POOL_PATH"
cat > "$SCRIPT_DIR/$STORAGE_POOL_XML" <<EOF
<pool type='dir'>
  <name>${STORAGE_POOL_NAME}</name>
  <target>
    <path>${STORAGE_POOL_PATH}</path>
    <permissions>
      <mode>0755</mode>
      <owner>-1</owner>
      <group>-1</group>
    </permissions>
  </target>
</pool>
EOF

if virsh pool-info "$STORAGE_POOL_NAME" &>/dev/null; then
    echo "Pool $STORAGE_POOL_NAME already exists."
else
    virsh pool-define "$SCRIPT_DIR/$STORAGE_POOL_XML"
    virsh pool-build "$STORAGE_POOL_NAME"
    virsh pool-autostart "$STORAGE_POOL_NAME"
    virsh pool-start "$STORAGE_POOL_NAME"
    echo "Pool $STORAGE_POOL_NAME started."
fi

# Ceph Pool
if [ -f "$CEPH_KEYRING_PATH" ]; then
    echo "--- Configuring Ceph ---"
    
    # Extract secret key
    # Assuming standard keyring format
    SECRET_KEY=$(grep "key =" "$CEPH_KEYRING_PATH" | awk '{print $3}')
    
    # Define Secret
    cat > "$SCRIPT_DIR/secret.xml" <<EOF
<secret ephemeral='no' private='no'>
  <uuid>${CEPH_UUID}</uuid>
  <usage type='ceph'>
    <name>client.${CEPH_CLIENT} secret</name>
  </usage>
</secret>
EOF
    
    if virsh secret-dumpxml "$CEPH_UUID" &>/dev/null; then
         echo "Secret $CEPH_UUID already exists."
    else
         virsh secret-define "$SCRIPT_DIR/secret.xml"
         virsh secret-set-value "$CEPH_UUID" --base64 "$SECRET_KEY"
         echo "Ceph secret defined."
    fi

    # Define Ceph Pool
    # Constructing monitor host list XML
    MON_HOSTS_XML=""
    for host in $CEPH_MON_HOSTS; do
        MON_HOSTS_XML="${MON_HOSTS_XML}<host name='${host}' port='6789'/>"
    done

    cat > "$SCRIPT_DIR/pool-ceph.xml" <<EOF
<pool type='rbd'>
  <name>${LIBVIRT_CEPH_POOL_NAME}</name>
  <source>
    <name>${CEPH_POOL}</name>
    ${MON_HOSTS_XML}
    <auth username='${CEPH_CLIENT}' type='ceph'>
      <secret uuid='${CEPH_UUID}'/>
    </auth>
  </source>
</pool>
EOF

    if virsh pool-info "$LIBVIRT_CEPH_POOL_NAME" &>/dev/null; then
        echo "Ceph pool $LIBVIRT_CEPH_POOL_NAME already exists."
    else
        virsh pool-define "$SCRIPT_DIR/pool-ceph.xml"
        virsh pool-autostart "$LIBVIRT_CEPH_POOL_NAME"
        virsh pool-start "$LIBVIRT_CEPH_POOL_NAME"
        echo "Ceph pool $LIBVIRT_CEPH_POOL_NAME started."
    fi
else
    echo "Warning: Ceph keyring not found at $CEPH_KEYRING_PATH. Skipping Ceph setup."
fi

# ==============================================================================
# 3. CloudInit & VM Provisioning
# ==============================================================================
echo "--- Preparing VM Provisioning ---"

# Ensure storage volume exists
if ! virsh vol-info --pool "$STORAGE_POOL_NAME" "$VM_IMAGE" &>/dev/null; then
    echo "Creating volume $VM_IMAGE in $STORAGE_POOL_NAME..."
    virsh vol-create-as "$STORAGE_POOL_NAME" "$VM_IMAGE" "${VM_DISK_SIZE}G" --format qcow2
fi

echo "Ready to install VM: $VM_NAME"
echo "Command:"
echo "virt-install \\"
echo "  --name \"$VM_NAME\" \\"
echo "  --ram \"$VM_RAM\" \\"
echo "  --vcpus \"$VM_VCPUS\" \\"
echo "  --os-variant \"$OS_VARIANT\" \\"
echo "  --disk vol=$STORAGE_POOL_NAME/$VM_IMAGE,bus=virtio \\"
echo "  --network network=$NETWORK_NAME,model=virtio \\"
echo "  --network network=$WG_NETWORK_NAME,model=virtio \\"
echo "  --graphics none \\"
echo "  --console pty,target_type=serial \\"
echo "  --location \"$ISO_PATH\" \\"
echo "  --extra-args 'console=ttyS0,115200n8 serial' \\"
echo "  --cloud-init user-data=$SCRIPT_DIR/user-data,meta-data=$SCRIPT_DIR/meta-data"

# Create simple CloudInit data
cat > "$SCRIPT_DIR/user-data" <<EOF
#cloud-config
users:
  - name: ${CLOUDINIT_USER}
    gecos: ${CLOUDINIT_GECOS}
    ssh_authorized_keys:
      - ${CLOUDINIT_SSH_KEY}
    sudo: ALL=(ALL) NOPASSWD:ALL
    groups: sudo, docker
    shell: /bin/bash

package_update: true
package_upgrade: true
packages:
  - qemu-guest-agent
  - net-tools
  - curl
  - git

timezone: ${TIMEZONE}
EOF

touch "$SCRIPT_DIR/meta-data"

echo "To launch the installation, run the virt-install command manually or uncomment it in the script."
# virt-install command commented out for safety to prevent accidental execution during bundle setup
# ...

echo "=== Setup Complete ==="
