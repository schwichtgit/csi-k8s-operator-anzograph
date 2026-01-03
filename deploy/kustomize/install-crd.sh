#!/bin/bash
set -e

# Install the CRD using server-side apply to avoid annotation size limits
echo "Installing AnzoGraph CRD..."
kubectl apply --server-side -f "$(dirname "$0")/base/crd.yaml"

echo "✓ CRD installed successfully"
echo ""
echo "Next steps:"
echo "  kubectl apply -k deploy/kustomize/operator"
echo "  kubectl apply -k deploy/kustomize/tenants/overlays/tenant1"
