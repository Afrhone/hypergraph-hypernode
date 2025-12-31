#!/bin/bash

# This script generates an Ed25519 key pair for the factory app.

set -e

# --- Configuration ---
KEY_DIR="configs/factory_app"
PRIVATE_KEY_PATH="$KEY_DIR/private_key.pem"
PUBLIC_KEY_PATH="$KEY_DIR/public_key.pem"

# --- 1. Create Directory ---
mkdir -p "$KEY_DIR"

# --- 2. Generate Key Pair ---
echo ">>> Generating key pair..."
openssl genpkey -algorithm ed25519 -out "$PRIVATE_KEY_PATH"
openssl pkey -in "$PRIVATE_KEY_PATH" -pubout -out "$PUBLIC_KEY_PATH"

# --- 3. Set Permissions ---
chmod 600 "$PRIVATE_KEY_PATH"

# --- 4. Display Results ---
echo ">>> Key pair generated successfully!"
echo "Private key: $PRIVATE_KEY_PATH"
echo "Public key: $PUBLIC_KEY_PATH"
