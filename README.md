# fleet-lab: AKS + Flux CD, all as code

A study lab for Flux CD and Infra around:
**Terraform** (modules, remote state, multi-env layout) → **Azure** (VNet, AKS with
Entra ID, Azure RBAC and workload identity) → **Flux CD** (installed as an AKS extension) →
**GitOps** for infra and apps → **GitHub Actions** with OIDC (no stored secrets).

```
fleet-lab/
├── terraform/
│   ├── bootstrap/        # one-time, local: state storage, env RGs, CI identity + OIDC
│   ├── modules/
│   │   ├── network/      # VNet, subnet, NSG
│   │   ├── aks/          # AKS: Entra ID + Azure RBAC, workload identity, CNI Overlay + Cilium
│   │   └── flux/         # microsoft.flux extension + Flux configuration -> this repo
│   └── env/dev/          # composes the modules; prod = copy with other values
├── infrastructure/       # cluster add-ons Flux applies first (Traefik ingress)
│   ├── base/
│   └── dev/
├── apps/                 # workloads Flux applies after infra (podinfo)
│   ├── base/
│   └── dev/
└── .github/workflows/
    ├── terraform.yml     # PR: plan · main: apply · manual: plan/apply/destroy
    └── manifests.yml     # kustomize build for every env overlay
```

How the pieces connect:

```
GitHub Actions --OIDC--> Azure (user-assigned identity, scoped to rg-fleetlab-dev)
      |
   terraform ---> VNet + AKS + Flux extension + Flux configuration
                                         |
                    Flux pulls this repo (public HTTPS) every 60s
                                         |
            fleet-infrastructure (./infrastructure/dev): Traefik
                                         | dependsOn
            fleet-apps (./apps/dev): podinfo behind Traefik ingress
```

---

## 0. Prerequisites for lab

- `az` CLI, `terraform` >= 1.6, `kubectl`, `kubelogin` (`az aks install-cli` installs both kubectl and kubelogin)
- optional: `flux` CLI (`brew install fluxcd/tap/flux` or https://fluxcd.io/flux/installation/), `gh`
- An Azure subscription where you are Owner (bootstrap creates role assignments)

## 1. Registering resource providers

```bash
az login
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
for ns in Microsoft.ContainerService Microsoft.KubernetesConfiguration \
          Microsoft.ManagedIdentity Microsoft.Network Microsoft.Storage; do
  az provider register --namespace $ns
done
az provider show -n Microsoft.KubernetesConfiguration --query registrationState
```

## 2. Bootstrap (local state, run once)

```bash
cd terraform/bootstrap
terraform init
terraform apply -var github_repo=<you>/fleet-lab
```

Put the outputs into GitHub repo **variables** (not secrets, because none of them are secret):

```bash
for v in AZURE_CLIENT_ID AZURE_TENANT_ID AZURE_SUBSCRIPTION_ID TFSTATE_STORAGE_ACCOUNT AKS_ADMIN_OBJECT_ID; do
  gh variable set $v --body "$(terraform output -raw $v)" --repo <you>/fleet-lab
done
```

Bootstrap state stays local in `terraform/bootstrap/terraform.tfstate` (gitignored).

## 3. Deploy dev through CI

GitHub → Actions → **terraform** → Run workflow → `apply`.

It takes about 10 minutes: VNet, then identity and role assignment, then AKS, then the Flux extension, then the Flux config.

Local alternative (same backend):
```bash
cd terraform/env/dev
terraform init -backend-config="storage_account_name=$(cd ../../bootstrap && terraform output -raw TFSTATE_STORAGE_ACCOUNT)"
terraform apply -var git_url=https://github.com/<you>/fleet-lab \
                -var 'admin_object_ids=["'$(az ad signed-in-user show --query id -o tsv)'"]'
```

## 4. Checks and looking around

```bash
az aks get-credentials -g rg-fleetlab-dev -n aks-fleetlab-dev
kubelogin convert-kubeconfig -l azurecli

kubectl get gitrepositories,kustomizations,helmreleases -A
flux get all -A                          # if flux CLI is installed
az k8s-configuration flux show -g rg-fleetlab-dev -c aks-fleetlab-dev -t managedClusters -n fleet

IP=$(kubectl -n traefik get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
curl -H "Host: podinfo.local" http://$IP      # "message": "hello from dev"
```

## 4b. Secrets: Key Vault + workload identity

A pod reads a Key Vault secret with **no secret in Git, in CI or in the cluster config**.
It proves who it is with its Kubernetes ServiceAccount token, and Entra ID trusts that
token through a federated credential.

```
Terraform                                   Flux (apps/base/secrets-demo)
---------                                   -----------------------------
kv-fleetlab-dev-xxxx (RBAC mode)            ServiceAccount secrets-demo
  secret demo-message                         annotation client-id = ${SECRETS_DEMO_CLIENT_ID}
id-fleetlab-dev-secrets-demo                SecretProviderClass kv-demo
  federated credential:                       vault ${KEY_VAULT_NAME}, clientID, tenantId
    issuer  = AKS OIDC issuer               Deployment secrets-demo (busybox)
    subject = system:serviceaccount:          CSI volume -> /mnt/secrets/demo-message
              secrets-demo:secrets-demo       env MESSAGE <- synced k8s Secret
  role: Key Vault Secrets User (this vault only)
AKS add-on: key_vault_secrets_provider (CSI driver, rotation every 2m)
```

**Terraform → Flux handoff.** The identity's client ID, the vault name and the tenant ID
are only known after `terraform apply`. Terraform passes them to Flux as
`post_build.substitute` on the `apps` Kustomization, and Flux replaces `${VARS}` in the
manifests at sync time. Git stays free of environment-specific IDs.

**What happens at pod start:**
1. kubelet asks the Secrets Store CSI driver to mount the `kv-demo` volume.
2. The driver gets a projected token for the pod's ServiceAccount (audience `api://AzureADTokenExchange`).
3. The Azure provider exchanges it with Entra ID. The federated credential must match the issuer and the subject (`system:serviceaccount:<ns>:<sa>`).
4. With the Entra token, it reads `demo-message` from Key Vault and writes it as a file.
5. `secretObjects` also mirrors it into a normal k8s Secret, which is used as an env var.

### One-time setup

- Register `Microsoft.KeyVault` (section 1).
- Re-run bootstrap (`terraform apply` in `terraform/bootstrap`, **with `github_oidc_subject_repo`**,
  best kept in a local `terraform.tfvars`). The plan should only **add** 3 resources:
  - `Key Vault Secrets Officer` for the CI identity on `rg-fleetlab-dev`, so CI can write secrets
    (data plane; Contributor only covers the management plane)
  - the custom role `fleetlab Key Vault purger` (`deletedVaults/read` + `deletedVaults/purge/action`)
  - its assignment to the CI identity at subscription scope. Without it, the daily destroy can't
    purge the soft-deleted vault and the next apply can't reuse the name.

### Try it

```bash
# Terraform values injected into Flux
kubectl -n flux-system get kustomization fleet-apps -o jsonpath='{.spec.postBuild}' | jq
kubectl -n secrets-demo get sa secrets-demo -o yaml          # real client ID in the annotation
kubectl -n secrets-demo get secretproviderclass kv-demo -o yaml

kubectl -n secrets-demo logs deploy/secrets-demo
# file: hello from Key Vault (dev)  env: hello from Key Vault (dev)

# Rotation
KV=$(az keyvault list -g rg-fleetlab-dev --query '[0].name' -o tsv)
az keyvault secret set --vault-name $KV -n demo-message --value "rotated!"
kubectl -n secrets-demo logs deploy/secrets-demo -f
# after ~2 min: file changes, env does NOT (env vars are set at container start)
kubectl -n secrets-demo rollout restart deploy/secrets-demo  # now env changes too
```

The next `terraform apply` puts the old value back, because Terraform owns that secret.
That's drift as well. For real secrets, Terraform creates the vault and the access, and
the value is written out of band.

### Design notes

- **One identity per workload**, least privilege: `Secrets User` on one vault, not the RG.
- **RBAC-mode vault** instead of access policies: the same Azure RBAC model as everything else, auditable.
- **CSI driver vs External Secrets Operator.** CSI keeps the secret out of etcd unless you opt in with
  `secretObjects`, and rotates files in place. ESO syncs Key Vault into k8s Secrets, which is simpler
  for apps that only read env vars. Both use workload identity underneath.
- **The add-on's own identity** (`azurekeyvaultsecretsprovider-*`) is not used. Per-app workload
  identities are more granular than one node-level identity.
- **Production differences:** purge protection on, 90-day soft delete, public network access off
  plus a private endpoint (Day 2: networking), and the secret value not in Terraform state.

## 5. Cost and cleanup ⚠️

Approximate running cost of dev: one Standard_B2s node, a public IP and Standard Load Balancer,
and storage, about **$1.5–2/day**. The AKS control plane is free on the Free tier.

Cleaning up:
- Actions → terraform → Run workflow → **destroy**, or `terraform destroy` in `terraform/env/dev`.
- The bootstrap resources (storage account, identity, empty RG) cost cents.
  Can be destroyed via `terraform destroy` in `terraform/bootstrap` when the lab is over.

## Features of the lab

- Remote state in Azure Storage with **Entra ID auth only** (shared keys disabled), versioning for recovery
- **OIDC federation** from GitHub, so no client secrets anywhere; CI identity is **scoped to the env RG**
- Reusable **modules** + per-env root modules; providers registered once, CI can't touch the subscription
- AKS: **local accounts disabled**, Entra ID + Azure RBAC, **workload identity**, **CNI Overlay + Cilium**,
  BYO VNet with a pre-created control-plane identity
- Flux as a **managed AKS extension**, configured from Terraform; Git is the source of truth for everything in-cluster
- Infra → apps ordering with `dependsOn`, drift detection, PR validation of overlays
- **Key Vault + workload identity**: per-app Entra identity federated to a ServiceAccount, RBAC-mode vault,
  secrets mounted by the **CSI driver** with rotation; Terraform outputs reach Flux via **postBuild substitution**
   and reword the providers bullet, since CI now has one tiny subscription-scope role:
- Reusable **modules** + per-env root modules; providers registered once; CI is RG-scoped except a
  custom role that can only purge soft-deleted Key Vaults
