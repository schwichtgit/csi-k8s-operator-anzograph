# AnzoGraph Kubernetes Operator - Multi-Tenant Deployment

This directory contains Kustomize configurations for deploying the AnzoGraph operator in a multi-tenant architecture.

## Architecture Overview

```plain
┌─────────────────────────────────────────┐
│   anzograph-operator namespace          │
│                                         │
│   ┌──────────────────────────────────┐  │
│   │ anzograph-operator               │  │
│   │ (watches all namespaces)         │  │
│   └──────────────────────────────────┘  │
│            │                            │
│            │ monitors                   │
└────────────┼────────────────────────────┘
             │
             ├──────────────┬──────────────┬──────────────┐
             ▼              ▼              ▼              ▼
    ┌─────────────┐ ┌─────────────┐ ┌─────────────┐ ┌─────────────┐
    │ tenant1     │ │ tenant2     │ │ tenant3     │ │ ...         │
    │             │ │             │ │             │ │             │
    │ AnzoGraph   │ │ AnzoGraph   │ │ AnzoGraph   │ │ AnzoGraph   │
    │ Database    │ │ Database    │ │ Database    │ │ Database    │
    └─────────────┘ └─────────────┘ └─────────────┘ └─────────────┘
```

### Key Components

- **One Operator**: Single operator deployment in `anzograph-operator` namespace
- **Multiple Tenants**: Each tenant gets its own namespace with isolated AnzoGraph database
- **Secure RBAC**: Operator can see cluster-wide but only modify authorized tenant namespaces
- **Docker Hub Images**: Uses public Docker Hub registry (no authentication needed)

## Prerequisites

- Kubernetes 1.25 - 1.35
- kubectl 1.25 - 1.35
- Cluster admin access for CRD and RBAC setup

## Quick Start

### 1. Install CRD (One-Time)

The CRD must be installed separately using server-side apply:

```bash
kubectl apply --server-side -f deploy/kustomize/base/crd.yaml
```

Verify:

```bash
kubectl get crd anzographs.anzograph.clusters.cambridgesemantics.com
```

### 2. Deploy Operator

```bash
kubectl apply -k deploy/kustomize/operator
```

This creates:

- Namespace: `anzograph-operator`
- Operator deployment (watches all namespaces with `WATCH_NAMESPACE=""`)
- ServiceAccount, Role, RoleBinding (for leader election)
- ClusterRole, ClusterRoleBinding (for cluster-wide resource watching)

Verify:

```bash
kubectl get pods -n anzograph-operator
kubectl logs -f deployment/anzograph-operator -n anzograph-operator
```

Expected output:

```text
successfully acquired lease anzograph-operator/8265b555...
Starting EventSource (Pods, Services, StatefulSets, etc.)
Starting Controller
Starting workers
```

### 3. Deploy Tenants

Deploy tenant1:

```bash
kubectl apply -k deploy/kustomize/tenants/overlays/tenant1
```

Deploy tenant2:

```bash
kubectl apply -k deploy/kustomize/tenants/overlays/tenant2
```

Verify:

```bash
kubectl get anzographs -A
kubectl get pods -n tenant1
kubectl get pods -n tenant2
```

## Adding New Tenants

### Option 1: Copy and Customize

```bash
# 1. Copy existing tenant as template
cp -r deploy/kustomize/tenants/overlays/tenant1 \
      deploy/kustomize/tenants/overlays/tenant3

# 2. Update all references from tenant1 to tenant3
cd deploy/kustomize/tenants/overlays/tenant3
find . -type f -name "*.yaml" -exec sed -i 's/tenant1/tenant3/g' {} +

# 3. Customize resources in anzograph.yaml
#    - CPU/memory: spec.db.nodeConfig.spec.template.spec.containers[].resources
#    - Storage: metadata.annotations (configStorageInGB, dataStorageInGB)
#    - Replicas: spec.db.nodeConfig.spec.replicas
nano anzograph.yaml

# 4. Deploy
kubectl apply -k deploy/kustomize/tenants/overlays/tenant3
```

### Option 2: From Scratch

Create directory structure:

```bash
mkdir -p deploy/kustomize/tenants/overlays/tenant3/rbac
```

Create files:

1. `namespace.yaml` - Define tenant namespace
2. `anzograph.yaml` - AnzoGraph CR with database configuration
3. `kustomization.yaml` - Kustomize configuration
4. `rbac/` - Copy from tenant1/rbac/

See `tenants/overlays/tenant1/` for examples.

## Customizing Tenant Configuration

Edit `tenants/overlays/<tenant-name>/anzograph.yaml`:

### Storage Configuration (Annotations)

```yaml
metadata:
  annotations:
    cambridgesemantics/configStorageInGB: "5" # Config volume
    cambridgesemantics/spillStorageInGB: "32" # Temporary data
    cambridgesemantics/dataStorageInGB: "100" # Persistent data
    cambridgesemantics/retainConfigStorage: "true" # Retain on deletion
    cambridgesemantics/retainDataStorage: "true" # Retain on deletion
```

### Resource Limits

```yaml
spec:
  db:
    nodeConfig:
      spec:
        replicas: 1 # Number of database pods
        template:
          spec:
            containers:
              - name: db
                resources:
                  limits:
                    cpu: 8000m # 8 cores
                    memory: 8Gi # 8 GB RAM
                  requests:
                    cpu: 8000m
                    memory: 8Gi
```

### Container Images

Current images (Docker Hub):

```yaml
- image: docker.io/cambridgesemantics/anzograph-db:3.3.0-r202509161010-b20250918060755
```

To update images, edit `deploy/kustomize/operator/resources/deployment.yaml` for operator and `tenants/overlays/<tenant>/anzograph.yaml` for databases.

## Undeploying

### Remove Specific Tenant

```bash
# Delete tenant (respects PVC retention annotations)
kubectl delete -k deploy/kustomize/tenants/overlays/tenant1

# Verify deletion
kubectl get anzographs -n tenant1  # Should be empty
kubectl get pvc -n tenant1         # May have retained PVCs

# Manually delete PVCs if needed
kubectl delete pvc -n tenant1 --all
```

### Remove All Tenants

```bash
# Delete all tenants first
kubectl delete -k deploy/kustomize/tenants/overlays/tenant1
kubectl delete -k deploy/kustomize/tenants/overlays/tenant2
# ... repeat for all tenants

# Verify no AnzoGraph instances remain
kubectl get anzographs -A
```

### Remove Operator

```bash
# Delete operator (after removing all tenants)
kubectl delete -k deploy/kustomize/operator

# Verify
kubectl get pods -n anzograph-operator  # Should be empty
```

### Remove CRD (Optional)

**WARNING**: This will delete ALL AnzoGraph resources cluster-wide.

```bash
kubectl delete -f deploy/kustomize/base/crd.yaml
```

## RBAC Architecture

The operator uses a **least-privilege security model** with split read/write permissions:

### ClusterRole (Cluster-Wide Read)

- **Read-only**: get, list, watch all namespaces for:
  - Pods, Services, ConfigMaps, Secrets, Events
  - StatefulSets, Deployments, ReplicaSets
  - Namespaces
- **Full access**: PersistentVolumes, AnzoGraph CRDs

### Role in anzograph-operator Namespace

- **Full access**: Leases (leader election), ConfigMaps, Events

### Role in Each Tenant Namespace

- **Full access** (create, update, delete):
  - Pods, Services, ConfigMaps, Secrets
  - StatefulSets, Deployments, ReplicaSets, DaemonSets
  - PersistentVolumeClaims
  - Certificates (cert-manager)

### Security Model

✅ Operator can **see** resources cluster-wide (for monitoring all tenants)
✅ Operator can **modify** resources only in authorized tenant namespaces
✅ Tenants are isolated - no cross-tenant access

## Monitoring and Verification

### Check Operator Status

```bash
# Operator pod status
kubectl get pods -n anzograph-operator

# Operator logs
kubectl logs -f deployment/anzograph-operator -n anzograph-operator

# Leader election status
kubectl get lease -n anzograph-operator
```

### Check Tenant Status

```bash
# List all AnzoGraph instances
kubectl get anzographs -A

# Describe specific instance
kubectl describe anzograph azg-tenant1 -n tenant1

# Check database pods
kubectl get pods -n tenant1 -l app_mgmt=anzograph-mgmt-grpc

# Check services
kubectl get svc -n tenant1

# Check PVCs
kubectl get pvc -n tenant1

# Database pod logs
kubectl logs -f anzograph-azg-tenant1-db-0 -n tenant1
```

### Check RBAC

```bash
# Verify operator can watch cluster-wide
kubectl auth can-i list pods \
  --as=system:serviceaccount:anzograph-operator:anzograph-operator

# Verify operator can create in tenant namespace
kubectl auth can-i create statefulsets \
  --as=system:serviceaccount:anzograph-operator:anzograph-operator \
  -n tenant1
```

## Troubleshooting

### CRD Installation Fails

**Error**: `metadata.annotations: Too long: may not be more than 262144 bytes`

**Solution**: Use server-side apply:

```bash
kubectl apply --server-side -f deploy/kustomize/base/crd.yaml
```

### Operator Pod Fails to Start

**Error**: `role.rbac.authorization.k8s.io "anzograph-operator" not found`

**Solution**: Apply updated RBAC:

```bash
kubectl apply -k deploy/kustomize/operator
kubectl rollout restart deployment/anzograph-operator -n anzograph-operator
```

### Operator Can't Watch Resources

**Error**: `pods is forbidden: cannot list resource "pods" at the cluster scope`

**Solution**: ClusterRole needs cluster-wide read permissions. Verify:

```bash
kubectl get clusterrole anzograph-operator -o yaml
```

Should include `get, list, watch` for Pods, Services, ConfigMaps, StatefulSets, etc.

### Tenant Pods Fail to Create

**Error**: `serviceaccount "anzograph-operator" not found`

**Solution**: AnzoGraph CRs should NOT specify serviceAccountName. Delete and recreate:

```bash
kubectl delete anzograph <name> -n <tenant-namespace>
kubectl apply -k deploy/kustomize/tenants/overlays/<tenant-name>
```

### PVCs Not Created

Check storage class:

```bash
kubectl get storageclass
kubectl describe pvc -n <tenant-namespace>
```

Ensure cluster has a default storage class or specify one in PVC spec.

### Database Won't Start

Check pod logs:

```bash
kubectl logs <pod-name> -n <tenant-namespace>
kubectl describe pod <pod-name> -n <tenant-namespace>
```

Common issues:

- Insufficient resources (CPU/memory)
- PVC not bound
- License configuration missing

## Advanced Operations

### Upgrading AnzoGraph Database

**IMPORTANT**: Persisted data is NOT portable between versions. Export data before upgrading.

```bash
# 1. Export data from running database
kubectl exec -n tenant1 anzograph-azg-tenant1-db-0 -- \
  azgctl -export /path/to/export.nq

# 2. Delete AnzoGraph instance
kubectl delete anzograph azg-tenant1 -n tenant1

# 3. Update image in anzograph.yaml

# 4. Redeploy with new version
kubectl apply -k deploy/kustomize/tenants/overlays/tenant1

# 5. Import data
kubectl exec -n tenant1 anzograph-azg-tenant1-db-0 -- \
  azgctl -import /path/to/export.nq
```

### Backup and Restore

#### Backup PVCs

```bash
# Create VolumeSnapshot (requires CSI driver with snapshot support)
kubectl create -f - <<EOF
apiVersion: snapshot.storage.k8s.io/v1
kind: VolumeSnapshot
metadata:
  name: azg-tenant1-data-snapshot
  namespace: tenant1
spec:
  source:
    persistentVolumeClaimName: data-persistence-anzograph-azg-tenant1-db-0
EOF
```

#### Restore from Backup

```bash
# Create PVC from snapshot
kubectl create -f - <<EOF
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: data-persistence-anzograph-azg-tenant1-db-0-restored
  namespace: tenant1
spec:
  dataSource:
    name: azg-tenant1-data-snapshot
    kind: VolumeSnapshot
    apiGroup: snapshot.storage.k8s.io
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 100Gi
EOF
```

### Scaling Database Replicas

Edit `anzograph.yaml`:

```yaml
spec:
  db:
    nodeConfig:
      spec:
        replicas: 3 # Increase from 1 to 3
```

Apply:

```bash
kubectl apply -k deploy/kustomize/tenants/overlays/tenant1
```

**Note**: Changing replicas may require data reinitialization.

## Files and Directory Structure

```plain
deploy/kustomize/
├── README.md                    # This file
├── install-crd.sh               # CRD installation script
│
├── base/                        # Base operator manifests
│   ├── crd.yaml                 # AnzoGraph CRD
│   ├── serviceaccount.yaml      # Operator ServiceAccount
│   ├── deployment.yaml          # Operator deployment
│   ├── clusterrole.yaml         # Cluster-wide permissions
│   └── tenant-role.yaml         # Template for tenant RBAC
│
├── operator/                    # Operator deployment overlay
│   ├── namespace.yaml           # anzograph-operator namespace
│   ├── role.yaml                # Leader election permissions
│   ├── rolebinding.yaml         # Operator namespace RBAC
│   ├── clusterrolebinding.yaml  # Cluster-wide RBAC
│   ├── kustomization.yaml       # Kustomize config
│   └── resources/               # Local copies of base resources
│
└── tenants/
    ├── base/                    # Tenant base configuration
    │   ├── role.yaml            # Tenant namespace permissions
    │   ├── rolebinding.yaml     # Tenant RBAC binding
    │   ├── anzograph-sample.yaml # Sample AnzoGraph CR
    │   └── kustomization.yaml
    │
    └── overlays/                # Per-tenant configurations
        ├── tenant1/
        │   ├── namespace.yaml
        │   ├── anzograph.yaml   # Tenant1 config (8 cores, 100GB)
        │   ├── kustomization.yaml
        │   └── rbac/            # Tenant1 RBAC
        │
        └── tenant2/
            ├── namespace.yaml
            ├── anzograph.yaml   # Tenant2 config (4 cores, 50GB)
            ├── kustomization.yaml
            └── rbac/            # Tenant2 RBAC
```

## Container Images

All images are pulled from Docker Hub (public, no authentication needed):

- **Operator**: `docker.io/cambridgesemantics/anzograph-operator:3.2.5-20250912031008`
- **Database**: `docker.io/cambridgesemantics/anzograph-db:3.3.0-r202509161010-b20250918060755`
- **Frontend**: `docker.io/cambridgesemantics/anzograph-frontend:3.3.0-i202509090053-b20250918060755`

## Additional Resources

- **Main README**: `../../README.md` - Overview and prerequisites
- **CLAUDE.md**: `../../CLAUDE.md` - Development and architecture documentation
- **Official Documentation**: https://docs.cambridgesemantics.com/
- **Docker Hub**:
  - https://hub.docker.com/r/cambridgesemantics/anzograph-operator
  - https://hub.docker.com/r/cambridgesemantics/anzograph-db
  - https://hub.docker.com/r/cambridgesemantics/anzograph-frontend

## Support

For issues and questions:

- **GitHub**: https://github.com/cambridgesemantics/csi-k8s-operator-anzograph
- **Documentation**: https://docs.cambridgesemantics.com/
