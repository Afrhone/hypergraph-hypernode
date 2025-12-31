#!/bin/bash
#
# Hypergraph Hypernode Installation Script
# One-command installation
#

set -e

echo "Installing Hypergraph Hypernode..."

# Detect OS
if [[ ! -f /etc/os-release ]]; then
    echo "Error: Cannot detect operating system"
    exit 1
fi

source /etc/os-release

# Run setup
./hypernode_bundle/setup-hypernode.sh "$@"

echo ""
echo "Installation complete!"
echo ""
echo "Next steps:"
echo "  1. Check status: ./cli/hypergraph-cli.sh status"
echo "  2. Access webapp: http://localhost:3000"
echo "  3. Read docs: cat README.md"
