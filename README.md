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
